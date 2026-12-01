//! A tiny, forgiving XML DOM parser — just enough for SEC ownership documents.
//!
//! Supports elements, text, entities, comments, CDATA and processing
//! instructions. Attributes are skipped (Form 4 data lives in element text).
//! All memory comes from the provided (arena) allocator.
const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Node = struct {
    name: []const u8,
    text: []const u8 = "",
    children: std.ArrayList(*Node) = .empty,

    pub fn child(self: *const Node, name: []const u8) ?*Node {
        for (self.children.items) |c| if (std.mem.eql(u8, c.name, name)) return c;
        return null;
    }

    /// Follows a "/"-separated path of child names.
    pub fn find(self: *const Node, path: []const u8) ?*Node {
        var cur: *const Node = self;
        var it = std.mem.splitScalar(u8, path, '/');
        while (it.next()) |part| {
            cur = cur.child(part) orelse return null;
        }
        return @constCast(cur);
    }

    /// Text of the node at `path`, or null if missing/empty.
    pub fn textAt(self: *const Node, path: []const u8) ?[]const u8 {
        const n = self.find(path) orelse return null;
        const t = std.mem.trim(u8, n.text, " \t\r\n");
        return if (t.len == 0) null else t;
    }

    pub const ChildIterator = struct {
        items: []const *Node,
        name: []const u8,
        i: usize = 0,

        pub fn next(it: *ChildIterator) ?*Node {
            while (it.i < it.items.len) {
                const n = it.items[it.i];
                it.i += 1;
                if (std.mem.eql(u8, n.name, it.name)) return n;
            }
            return null;
        }
    };

    pub fn childrenNamed(self: *const Node, name: []const u8) ChildIterator {
        return .{ .items = self.children.items, .name = name };
    }
};

pub const ParseError = error{ InvalidXml, OutOfMemory };

/// Parses `src` and returns the root element.
pub fn parse(arena: Allocator, src: []const u8) ParseError!*Node {
    var stack: std.ArrayList(*Node) = .empty;
    var texts: std.ArrayList(std.ArrayList(u8)) = .empty;
    var root: ?*Node = null;
    var i: usize = 0;

    while (i < src.len) {
        if (src[i] != '<') {
            const end = std.mem.indexOfScalarPos(u8, src, i, '<') orelse src.len;
            if (texts.items.len > 0) try decodeInto(arena, &texts.items[texts.items.len - 1], src[i..end]);
            i = end;
            continue;
        }
        const rest = src[i..];
        if (std.mem.startsWith(u8, rest, "<?")) {
            i = skipPast(src, i, "?>") orelse return error.InvalidXml;
        } else if (std.mem.startsWith(u8, rest, "<!--")) {
            i = skipPast(src, i, "-->") orelse return error.InvalidXml;
        } else if (std.mem.startsWith(u8, rest, "<![CDATA[")) {
            const start = i + 9;
            const end = std.mem.indexOfPos(u8, src, start, "]]>") orelse return error.InvalidXml;
            if (texts.items.len > 0) try texts.items[texts.items.len - 1].appendSlice(arena, src[start..end]);
            i = end + 3;
        } else if (std.mem.startsWith(u8, rest, "<!")) {
            i = skipPast(src, i, ">") orelse return error.InvalidXml;
        } else if (std.mem.startsWith(u8, rest, "</")) {
            const end = std.mem.indexOfScalarPos(u8, src, i, '>') orelse return error.InvalidXml;
            if (stack.items.len == 0) return error.InvalidXml;
            const node = stack.pop().?;
            var t = texts.pop().?;
            node.text = t.toOwnedSlice(arena) catch return error.OutOfMemory;
            i = end + 1;
        } else {
            // Start tag: <name attr="..." ...> or <name .../>
            var j = i + 1;
            while (j < src.len and !isNameEnd(src[j])) j += 1;
            const name = src[i + 1 .. j];
            if (name.len == 0) return error.InvalidXml;
            // Skip attributes, respecting quotes.
            var quote: u8 = 0;
            while (j < src.len) : (j += 1) {
                const c = src[j];
                if (quote != 0) {
                    if (c == quote) quote = 0;
                } else if (c == '"' or c == '\'') {
                    quote = c;
                } else if (c == '>') break;
            }
            if (j >= src.len) return error.InvalidXml;
            const self_closing = src[j - 1] == '/';

            const node = try arena.create(Node);
            node.* = .{ .name = name };
            if (stack.items.len > 0) {
                try stack.items[stack.items.len - 1].children.append(arena, node);
            } else if (root == null) {
                root = node;
            }
            if (!self_closing) {
                try stack.append(arena, node);
                try texts.append(arena, .empty);
            }
            i = j + 1;
        }
    }
    return root orelse error.InvalidXml;
}

fn isNameEnd(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\r' or c == '\n' or c == '/' or c == '>';
}

fn skipPast(src: []const u8, from: usize, needle: []const u8) ?usize {
    const idx = std.mem.indexOfPos(u8, src, from, needle) orelse return null;
    return idx + needle.len;
}

fn decodeInto(arena: Allocator, out: *std.ArrayList(u8), s: []const u8) !void {
    var i: usize = 0;
    while (i < s.len) {
        if (s[i] == '&') {
            if (std.mem.indexOfScalarPos(u8, s, i, ';')) |semi| {
                const ent = s[i + 1 .. semi];
                if (decodeEntity(ent)) |cp| {
                    var buf: [4]u8 = undefined;
                    const n = std.unicode.utf8Encode(cp, &buf) catch 0;
                    try out.appendSlice(arena, buf[0..n]);
                    i = semi + 1;
                    continue;
                }
            }
        }
        try out.append(arena, s[i]);
        i += 1;
    }
}

fn decodeEntity(e: []const u8) ?u21 {
    if (std.mem.eql(u8, e, "amp")) return '&';
    if (std.mem.eql(u8, e, "lt")) return '<';
    if (std.mem.eql(u8, e, "gt")) return '>';
    if (std.mem.eql(u8, e, "quot")) return '"';
    if (std.mem.eql(u8, e, "apos")) return '\'';
    if (e.len > 1 and e[0] == '#') {
        const v = if (e[1] == 'x' or e[1] == 'X')
            std.fmt.parseInt(u21, e[2..], 16)
        else
            std.fmt.parseInt(u21, e[1..], 10);
        return v catch null;
    }
    return null;
}

test "parse nested elements and entities" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const doc =
        \\<?xml version="1.0"?>
        \\<!-- comment -->
        \\<root a="1>2">
        \\  <issuer><issuerName>AT&amp;T &#38; Co</issuerName></issuer>
        \\  <t><v>1</v></t><t><v>2</v><footnoteId id="F1"/></t>
        \\  <c><![CDATA[<raw>]]></c>
        \\</root>
    ;
    const root = try parse(arena, doc);
    try std.testing.expectEqualStrings("root", root.name);
    try std.testing.expectEqualStrings("AT&T & Co", root.textAt("issuer/issuerName").?);
    try std.testing.expectEqualStrings("<raw>", root.textAt("c").?);
    var it = root.childrenNamed("t");
    var n: usize = 0;
    while (it.next()) |_| n += 1;
    try std.testing.expectEqual(@as(usize, 2), n);
    try std.testing.expect(root.textAt("missing/path") == null);
}
