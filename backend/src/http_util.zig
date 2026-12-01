//! Request-target parsing helpers.
const std = @import("std");

pub const Target = struct {
    path: []const u8,
    query: []const u8,

    pub fn parse(target: []const u8) Target {
        const q = std.mem.indexOfScalar(u8, target, '?');
        return .{
            .path = if (q) |i| target[0..i] else target,
            .query = if (q) |i| target[i + 1 ..] else "",
        };
    }

    /// Returns the URL-decoded value of query parameter `name`, decoded into `buf`.
    /// Empty values are treated as absent.
    pub fn param(self: Target, name: []const u8, buf: []u8) ?[]const u8 {
        var it = std.mem.splitScalar(u8, self.query, '&');
        while (it.next()) |pair| {
            const eq = std.mem.indexOfScalar(u8, pair, '=') orelse pair.len;
            if (!std.mem.eql(u8, pair[0..eq], name)) continue;
            if (eq >= pair.len) return null;
            const v = percentDecode(pair[eq + 1 ..], buf) orelse return null;
            return if (v.len == 0) null else v;
        }
        return null;
    }
};

/// Decodes %XX and '+' into `buf`. Returns null if `buf` is too small or input is malformed.
pub fn percentDecode(s: []const u8, buf: []u8) ?[]const u8 {
    var o: usize = 0;
    var i: usize = 0;
    while (i < s.len) : (o += 1) {
        if (o >= buf.len) return null;
        switch (s[i]) {
            '+' => {
                buf[o] = ' ';
                i += 1;
            },
            '%' => {
                if (i + 3 > s.len) return null;
                buf[o] = std.fmt.parseInt(u8, s[i + 1 .. i + 3], 16) catch return null;
                i += 3;
            },
            else => |c| {
                buf[o] = c;
                i += 1;
            },
        }
    }
    return buf[0..o];
}

test "target parsing" {
    const t = Target.parse("/api/search?q=Tesla+Inc%2E&days=&limit=5");
    try std.testing.expectEqualStrings("/api/search", t.path);
    var buf: [64]u8 = undefined;
    try std.testing.expectEqualStrings("Tesla Inc.", t.param("q", &buf).?);
    try std.testing.expect(t.param("days", &buf) == null);
    try std.testing.expect(t.param("missing", &buf) == null);
    try std.testing.expectEqualStrings("5", t.param("limit", &buf).?);
    try std.testing.expect(percentDecode("%4", &buf) == null);
}
