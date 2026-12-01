//! Small civil-date helpers (proleptic Gregorian, UTC).
const std = @import("std");

pub const Date = struct {
    year: u16,
    month: u8,
    day: u8,

    /// Days since 1970-01-01 -> Date (Howard Hinnant's algorithm).
    pub fn fromEpochDays(days: i64) Date {
        const z = days + 719468;
        const era = @divFloor(z, 146097);
        const doe: i64 = z - era * 146097;
        const yoe = @divFloor(doe - @divFloor(doe, 1460) + @divFloor(doe, 36524) - @divFloor(doe, 146096), 365);
        const doy = doe - (365 * yoe + @divFloor(yoe, 4) - @divFloor(yoe, 100));
        const mp = @divFloor(5 * doy + 2, 153);
        const d = doy - @divFloor(153 * mp + 2, 5) + 1;
        const m = if (mp < 10) mp + 3 else mp - 9;
        const y = yoe + era * 400 + @as(i64, if (m <= 2) 1 else 0);
        return .{ .year = @intCast(y), .month = @intCast(m), .day = @intCast(d) };
    }

    /// Date -> days since 1970-01-01.
    pub fn toEpochDays(self: Date) i64 {
        const y: i64 = @as(i64, self.year) - @as(i64, if (self.month <= 2) 1 else 0);
        const era = @divFloor(y, 400);
        const yoe = y - era * 400;
        const m: i64 = self.month;
        const doy = @divFloor(153 * (if (m > 2) m - 3 else m + 9) + 2, 5) + @as(i64, self.day) - 1;
        const doe = yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy;
        return era * 146097 + doe - 719468;
    }

    pub fn today(io: std.Io) Date {
        const secs = std.Io.Timestamp.now(io, .real).toSeconds();
        return fromEpochDays(@divFloor(secs, 86400));
    }

    pub fn addDays(self: Date, n: i64) Date {
        return fromEpochDays(self.toEpochDays() + n);
    }

    /// 0 = Monday ... 6 = Sunday
    pub fn weekday(self: Date) u3 {
        return @intCast(@mod(self.toEpochDays() + 3, 7));
    }

    pub fn isWeekend(self: Date) bool {
        return self.weekday() >= 5;
    }

    pub fn quarter(self: Date) u8 {
        return (self.month - 1) / 3 + 1;
    }

    /// Parses "YYYY-MM-DD".
    pub fn parse(s: []const u8) !Date {
        if (s.len != 10 or s[4] != '-' or s[7] != '-') return error.InvalidDate;
        const d: Date = .{
            .year = try std.fmt.parseInt(u16, s[0..4], 10),
            .month = try std.fmt.parseInt(u8, s[5..7], 10),
            .day = try std.fmt.parseInt(u8, s[8..10], 10),
        };
        if (d.month < 1 or d.month > 12 or d.day < 1 or d.day > 31) return error.InvalidDate;
        return d;
    }

    /// Writes "YYYY-MM-DD" into `buf` (needs 10 bytes).
    pub fn iso(self: Date, buf: *[10]u8) []const u8 {
        return std.fmt.bufPrint(buf, "{d:0>4}-{d:0>2}-{d:0>2}", .{ self.year, self.month, self.day }) catch unreachable;
    }

    /// Writes "YYYYMMDD" into `buf` (needs 8 bytes).
    pub fn compact(self: Date, buf: *[8]u8) []const u8 {
        return std.fmt.bufPrint(buf, "{d:0>4}{d:0>2}{d:0>2}", .{ self.year, self.month, self.day }) catch unreachable;
    }

    pub fn order(a: Date, b: Date) std.math.Order {
        return std.math.order(a.toEpochDays(), b.toEpochDays());
    }
};

test "epoch roundtrip" {
    const d = try Date.parse("2026-11-24");
    try std.testing.expectEqual(d, Date.fromEpochDays(d.toEpochDays()));
    try std.testing.expectEqual(@as(u3, 1), d.weekday()); // Tuesday
    try std.testing.expectEqual(@as(i64, 0), (try Date.parse("1970-01-01")).toEpochDays());
    try std.testing.expectEqual(@as(u8, 4), d.quarter());
    var buf: [8]u8 = undefined;
    try std.testing.expectEqualStrings("20261124", d.compact(&buf));
}
