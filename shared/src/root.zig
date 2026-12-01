//! Code shared between the market jobs and the API.
const std = @import("std");

pub const pg = @import("pg.zig");
pub const Date = @import("date.zig").Date;
pub const http = @import("http.zig");
pub const csv = @import("csv.zig");

/// Reads an environment variable or returns `default`.
pub fn env(map: *const std.process.Environ.Map, key: []const u8, default: []const u8) []const u8 {
    return map.get(key) orelse default;
}

/// Reads a required environment variable; exits with an error message if
/// it is missing or empty.
pub fn envRequired(map: *const std.process.Environ.Map, key: []const u8) []const u8 {
    const v = map.get(key) orelse "";
    if (std.mem.trim(u8, v, " ").len == 0) {
        std.log.err("missing required environment variable {s}", .{key});
        std.process.exit(2);
    }
    return v;
}

test {
    std.testing.refAllDecls(@This());
    _ = @import("date.zig");
    _ = @import("csv.zig");
}
