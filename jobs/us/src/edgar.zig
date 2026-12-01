//! SEC EDGAR access: polite rate-limited HTTP client and daily index parsing.
//!
//! SEC fair-access policy: max 10 requests/second and a descriptive
//! User-Agent containing contact information.
//! https://www.sec.gov/os/accessing-edgar-data
const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const shared = @import("shared");
const Date = shared.Date;

pub const base_url = "https://www.sec.gov/Archives/";

/// SEC asks for at most 10 requests/second; 125ms keeps us at 8/s.
pub const min_interval_ms = 125;

pub fn client(gpa: Allocator, io: Io, user_agent: []const u8) shared.http.Client {
    return .init(gpa, io, user_agent, min_interval_ms);
}

/// URL of the daily form-type index, e.g.
/// https://www.sec.gov/Archives/edgar/daily-index/2026/QTR4/form.20261124.idx
pub fn dailyIndexUrl(allocator: Allocator, day: Date) ![]u8 {
    var buf: [8]u8 = undefined;
    return std.fmt.allocPrint(allocator, base_url ++ "edgar/daily-index/{d}/QTR{d}/form.{s}.idx", .{
        day.year, day.quarter(), day.compact(&buf),
    });
}

pub const IndexEntry = struct {
    form_type: []const u8,
    /// e.g. "edgar/data/1770787/0001610717-26-000466.txt"
    path: []const u8,

    pub fn accession(self: IndexEntry) []const u8 {
        const base = std.fs.path.basename(self.path);
        return if (std.mem.endsWith(u8, base, ".txt")) base[0 .. base.len - 4] else base;
    }
};

/// Returns the unique Form 4 / 4/A filings listed in a daily form index.
/// Each filing appears twice (under issuer and reporting owner); we dedupe
/// by accession number. Slices point into `index`.
pub fn parseFormIndex(allocator: Allocator, index: []const u8) ![]IndexEntry {
    var out: std.ArrayList(IndexEntry) = .empty;
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    defer seen.deinit(allocator);

    var lines = std.mem.splitScalar(u8, index, '\n');
    var in_body = false;
    while (lines.next()) |raw| {
        const line = std.mem.trimEnd(u8, raw, " \r");
        if (!in_body) {
            if (std.mem.startsWith(u8, line, "-----")) in_body = true;
            continue;
        }
        // Form type is the first whitespace-delimited token; the path is the last.
        const sp = std.mem.indexOfScalar(u8, line, ' ') orelse continue;
        const form = line[0..sp];
        if (!std.mem.eql(u8, form, "4") and !std.mem.eql(u8, form, "4/A")) continue;
        const last_sp = std.mem.lastIndexOfScalar(u8, line, ' ') orelse continue;
        const path = line[last_sp + 1 ..];
        if (!std.mem.startsWith(u8, path, "edgar/data/")) continue;
        const entry: IndexEntry = .{ .form_type = form, .path = path };
        const gop = try seen.getOrPut(allocator, entry.accession());
        if (gop.found_existing) continue;
        try out.append(allocator, entry);
    }
    return out.toOwnedSlice(allocator);
}

test "parse form index" {
    const idx =
        \\Form Type   Company Name      CIK   Date Filed  File Name
        \\-----------------------------------------------------------
        \\1-A-W            Nextchip Inc.          2155037     20261124    edgar/data/2155037/0002155037-26-000004.txt
        \\4                10x Genomics, Inc.     1770787     20261124    edgar/data/1770787/0001610717-26-000466.txt
        \\4                Teichmann Sarah A.     2030916     20261124    edgar/data/2030916/0001610717-26-000466.txt
        \\4/A              Foo Corp               123         20261124    edgar/data/123/0000000123-26-000001.txt
        \\424B2            Bar                    9           20261124    edgar/data/9/0000000009-26-000001.txt
    ;
    const entries = try parseFormIndex(std.testing.allocator, idx);
    defer std.testing.allocator.free(entries);
    try std.testing.expectEqual(@as(usize, 2), entries.len);
    try std.testing.expectEqualStrings("0001610717-26-000466", entries[0].accession());
    try std.testing.expectEqualStrings("4/A", entries[1].form_type);
}

test "daily index url" {
    const url = try dailyIndexUrl(std.testing.allocator, try Date.parse("2026-11-24"));
    defer std.testing.allocator.free(url);
    try std.testing.expectEqualStrings("https://www.sec.gov/Archives/edgar/daily-index/2026/QTR4/form.20261124.idx", url);
}
