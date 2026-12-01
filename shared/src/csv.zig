//! Minimal delimited-text reader (RFC 4180 quoting) plus encoding helpers.
const std = @import("std");
const Allocator = std.mem.Allocator;

/// Converts UTF-16LE bytes (optionally with BOM) to UTF-8. If the input
/// does not look like UTF-16LE (no NUL high bytes), returns a copy.
pub fn toUtf8(allocator: Allocator, bytes: []const u8) ![]u8 {
    var data = bytes;
    const has_bom = data.len >= 2 and data[0] == 0xFF and data[1] == 0xFE;
    if (has_bom) data = data[2..];
    const looks_utf16 = has_bom or (data.len >= 2 and data[1] == 0 and data[0] != 0);
    if (!looks_utf16) {
        if (std.mem.startsWith(u8, data, "\xEF\xBB\xBF")) return allocator.dupe(u8, data[3..]);
        return allocator.dupe(u8, data);
    }
    const n = data.len / 2;
    const units = try allocator.alloc(u16, n);
    defer allocator.free(units);
    for (units, 0..) |*u, i| u.* = std.mem.readInt(u16, data[i * 2 ..][0..2], .little);
    return std.unicode.utf16LeToUtf8Alloc(allocator, units) catch error.InvalidEncoding;
}

/// Iterates records; each call to `next` returns the fields of one record.
/// Field slices point into the input, except quoted fields containing
/// escaped quotes, which are unescaped into `arena`.
pub const Reader = struct {
    data: []const u8,
    sep: u8,
    pos: usize = 0,
    arena: Allocator,
    fields: std.ArrayList([]const u8) = .empty,

    pub fn init(arena: Allocator, data: []const u8, sep: u8) Reader {
        return .{ .data = data, .sep = sep, .arena = arena };
    }

    pub fn next(self: *Reader) !?[]const []const u8 {
        // Skip blank lines.
        while (self.pos < self.data.len and (self.data[self.pos] == '\n' or self.data[self.pos] == '\r')) self.pos += 1;
        if (self.pos >= self.data.len) return null;
        self.fields.clearRetainingCapacity();

        while (true) {
            const field = try self.readField();
            try self.fields.append(self.arena, field);
            if (self.pos >= self.data.len) break;
            const c = self.data[self.pos];
            if (c == self.sep) {
                self.pos += 1;
                continue;
            }
            // end of record
            if (c == '\r') self.pos += 1;
            if (self.pos < self.data.len and self.data[self.pos] == '\n') self.pos += 1;
            break;
        }
        return self.fields.items;
    }

    fn readField(self: *Reader) ![]const u8 {
        const d = self.data;
        if (self.pos < d.len and d[self.pos] == '"') {
            self.pos += 1;
            const start = self.pos;
            var escaped = false;
            while (self.pos < d.len) {
                if (d[self.pos] == '"') {
                    if (self.pos + 1 < d.len and d[self.pos + 1] == '"') {
                        escaped = true;
                        self.pos += 2;
                        continue;
                    }
                    break;
                }
                self.pos += 1;
            }
            const raw = d[start..@min(self.pos, d.len)];
            if (self.pos < d.len) self.pos += 1; // closing quote
            if (!escaped) return raw;
            return std.mem.replaceOwned(u8, self.arena, raw, "\"\"", "\"");
        }
        const start = self.pos;
        while (self.pos < d.len and d[self.pos] != self.sep and d[self.pos] != '\n' and d[self.pos] != '\r') self.pos += 1;
        return d[start..self.pos];
    }
};

test "reader handles quotes and separators" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var r = Reader.init(arena_state.allocator(), "a;b;c;\r\n\"x;y\";\"say \"\"hi\"\"\";;\n\n1;2\n", ';');
    const r1 = (try r.next()).?;
    try std.testing.expectEqual(@as(usize, 4), r1.len); // trailing separator => empty last field
    try std.testing.expectEqualStrings("c", r1[2]);
    const r2 = (try r.next()).?;
    try std.testing.expectEqualStrings("x;y", r2[0]);
    try std.testing.expectEqualStrings("say \"hi\"", r2[1]);
    try std.testing.expectEqualStrings("", r2[2]);
    const r3 = (try r.next()).?;
    try std.testing.expectEqualStrings("2", r3[1]);
    try std.testing.expect((try r.next()) == null);
}

test "utf16 decoding" {
    const a = std.testing.allocator;
    const out = try toUtf8(a, "H\x00\xe4\x00;\x00");
    defer a.free(out);
    try std.testing.expectEqualStrings("Hä;", out);
    const plain = try toUtf8(a, "abc");
    defer a.free(plain);
    try std.testing.expectEqualStrings("abc", plain);
}
