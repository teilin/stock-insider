//! Swedish insider-trading job (Finansinspektionen Insynsregistret).
//!
//! For each publication day, downloads FI's CSV export, keeps the current
//! (non-revised, non-cancelled) rows, groups them into notices and replaces
//! that day's SE data in the database. FI revises notices after the fact,
//! so recent days are re-synced on every run (default: last 7 days).
//!
//! Usage: insider-job-se [--days N] [--from YYYY-MM-DD] [--to YYYY-MM-DD]
//!                       [--dry-run] [--file PATH]
//!
//! Environment:
//!   DATABASE_URL   libpq connection string (not needed with --dry-run/--file)
//!   FI_USER_AGENT  optional User-Agent for requests to fi.se
const std = @import("std");
const shared = @import("shared");
const Date = shared.Date;
const pg = shared.pg;
const fi = @import("fi.zig");
const store = @import("store.zig");

const usage =
    \\Usage: insider-job-se [options]
    \\
    \\  --days N           Re-sync the last N publication days up to today (default 7)
    \\  --from YYYY-MM-DD  First publication day (overrides --days)
    \\  --to YYYY-MM-DD    Last publication day (default today)
    \\  --dry-run          Fetch and parse, but do not touch the database
    \\  --file PATH        Parse a local FI export and print it
    \\
;

const Options = struct {
    from: Date,
    to: Date,
    dry_run: bool = false,
    file: ?[]const u8 = null,
};

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const gpa = init.gpa;
    const arena = init.arena.allocator();

    const opts = parseArgs(arena, init.minimal.args, io) catch |err| {
        std.log.err("invalid arguments: {t}", .{err});
        std.debug.print("{s}", .{usage});
        std.process.exit(2);
    };

    if (opts.file) |path| {
        const data = try std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(64 * 1024 * 1024));
        defer gpa.free(data);
        var a = std.heap.ArenaAllocator.init(gpa);
        defer a.deinit();
        const rows = try fi.parseExport(a.allocator(), data);
        logNotices(try fi.groupNotices(a.allocator(), rows));
        return;
    }

    const ua = shared.env(init.environ_map, "FI_USER_AGENT", "stock-insider/0.1 (insider trading aggregator)");
    var client = shared.http.Client.init(gpa, io, ua, 1000); // at most one request per second
    defer client.deinit();

    var conn: ?pg.Conn = null;
    if (!opts.dry_run) conn = try pg.Conn.connect(shared.envRequired(init.environ_map, "DATABASE_URL"));
    defer if (conn) |c| c.close();

    var stats: Stats = .{};
    var window_start = opts.from;
    while (window_start.order(opts.to) != .gt) {
        const window_end = Date.fromEpochDays(@min(window_start.addDays(window_days - 1).toEpochDays(), opts.to.toEpochDays()));
        processRange(gpa, &client, conn, window_start, window_end, &stats);
        window_start = window_end.addDays(1);
    }

    std.log.info("done: {d} days, {d} notices, {d} transactions, {d} days failed", .{ stats.days, stats.notices, stats.transactions, stats.failed });
    if (stats.failed > 0) std.process.exit(1);
}

/// FI takes ~5s per export regardless of range, so fetch a week at a time.
const window_days = 7;

const Stats = struct { days: usize = 0, notices: usize = 0, transactions: usize = 0, failed: usize = 0 };

fn processRange(gpa: std.mem.Allocator, client: *shared.http.Client, conn: ?pg.Conn, from: Date, to: Date, stats: *Stats) void {
    var b1: [10]u8 = undefined;
    var b2: [10]u8 = undefined;
    const ndays: usize = @intCast(to.toEpochDays() - from.toEpochDays() + 1);

    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const rows = fetch(arena, client, from, to) catch |err| {
        std.log.err("{s}..{s}: {t}", .{ from.iso(&b1), to.iso(&b2), err });
        stats.failed += ndays;
        return;
    };

    // The export silently truncates at 1000 rows: never store partial data.
    if (rows.len >= fi.export_row_cap) {
        if (ndays == 1) {
            std.log.err("{s}: export returned {d} rows (cap) - skipping to avoid partial data", .{ from.iso(&b1), rows.len });
            stats.failed += 1;
            return;
        }
        const mid = from.addDays(@intCast(ndays / 2 - 1));
        processRange(gpa, client, conn, from, mid, stats);
        processRange(gpa, client, conn, mid.addDays(1), to, stats);
        return;
    }

    // Replace every day in the window, including days with no rows, so
    // notices cancelled after publication disappear.
    var day = from;
    while (day.order(to) != .gt) : (day = day.addDays(1)) {
        var buf: [10]u8 = undefined;
        const iso = day.iso(&buf);
        var day_rows: std.ArrayList(fi.Row) = .empty;
        for (rows) |r| {
            if (std.mem.startsWith(u8, r.published, iso)) day_rows.append(arena, r) catch {};
        }
        processDay(arena, conn, iso, day_rows.items, stats) catch |err| {
            std.log.err("{s}: {t}", .{ iso, err });
            stats.failed += 1;
        };
    }
}

fn fetch(arena: std.mem.Allocator, client: *shared.http.Client, from: Date, to: Date) ![]fi.Row {
    const url = try fi.exportUrl(arena, from, to);
    const raw = try client.get(arena, url);
    return fi.parseExport(arena, raw);
}

fn processDay(arena: std.mem.Allocator, conn: ?pg.Conn, iso: []const u8, rows: []const fi.Row, stats: *Stats) !void {
    const notices = try fi.groupNotices(arena, rows);
    stats.days += 1;
    if (conn) |c| {
        const res = try store.replaceDay(c, arena, iso, notices);
        std.log.info("{s}: {d} notices, {d} transactions ({d} revised/cancelled rows dropped, {d} filings replaced)", .{
            iso, res.notices, res.transactions, rows.len - countCurrent(rows), res.removed,
        });
        stats.notices += res.notices;
        stats.transactions += res.transactions;
        return;
    }
    var txns: usize = 0;
    for (notices) |n| txns += n.rows.items.len;
    std.log.info("{s}: {d} rows, {d} notices, {d} current transactions", .{ iso, rows.len, notices.len, txns });
    stats.notices += notices.len;
    stats.transactions += txns;
}

fn countCurrent(rows: []const fi.Row) usize {
    var n: usize = 0;
    for (rows) |r| {
        if (r.isCurrent()) n += 1;
    }
    return n;
}

fn logNotices(notices: []const fi.Notice) void {
    for (notices) |n| {
        const r = n.first();
        std.log.info("{s} {s} | {s} ({s}){s}", .{
            r.published, r.issuer, r.pdmr, r.position, if (r.associate) " [via associate]" else "",
        });
        for (n.rows.items) |t| {
            const m = fi.mapNature(t.nature, t.share_program);
            std.log.info("    {s} {s} ({s}) {s} x {s} {s} @ {s}{s}", .{
                t.trade_date orelse "?", m.code,                 t.nature,
                t.volume orelse "?",     t.instrument_name,      t.currency,
                t.price orelse "?",      if (fi.isDerivative(t.instrument_type)) " [derivative]" else "",
            });
        }
    }
}

fn parseArgs(arena: std.mem.Allocator, args: std.process.Args, io: std.Io) !Options {
    const argv = try args.toSlice(arena);
    const today = Date.today(io);
    var days: i64 = 7;
    var from: ?Date = null;
    var opts: Options = .{ .from = today, .to = today };

    var i: usize = 1;
    while (i < argv.len) : (i += 1) {
        const a = argv[i];
        if (std.mem.eql(u8, a, "--help") or std.mem.eql(u8, a, "-h")) {
            std.debug.print("{s}", .{usage});
            std.process.exit(0);
        } else if (std.mem.eql(u8, a, "--dry-run")) {
            opts.dry_run = true;
        } else {
            i += 1;
            if (i >= argv.len) return error.MissingValue;
            const v = argv[i];
            if (std.mem.eql(u8, a, "--days")) {
                days = try std.fmt.parseInt(i64, v, 10);
            } else if (std.mem.eql(u8, a, "--from")) {
                from = try Date.parse(v);
            } else if (std.mem.eql(u8, a, "--to")) {
                opts.to = try Date.parse(v);
            } else if (std.mem.eql(u8, a, "--file")) {
                opts.file = v;
            } else return error.UnknownArgument;
        }
    }
    opts.from = from orelse opts.to.addDays(-(days - 1));
    return opts;
}

test {
    _ = @import("fi.zig");
}
