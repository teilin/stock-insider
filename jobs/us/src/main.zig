//! US insider-trading job.
//!
//! Downloads SEC EDGAR daily form indexes, fetches every Form 4 / 4/A filed
//! on each day, parses the ownership XML and stores the transactions.
//! Days that were fully processed are recorded in `job_runs` and skipped
//! on later runs, so the job is safe to run repeatedly (e.g. from cron).
//!
//! Usage: insider-job-us [--days N] [--from YYYY-MM-DD] [--to YYYY-MM-DD]
//!                       [--limit N] [--force] [--dry-run] [--file PATH]
//!
//! Environment:
//!   DATABASE_URL    libpq connection string (not needed with --dry-run/--file)
//!   SEC_USER_AGENT  "Company Name contact@example.com" (required by the SEC)
const std = @import("std");
const shared = @import("shared");
const Date = shared.Date;
const pg = shared.pg;
const edgar = @import("edgar.zig");
const form4 = @import("form4.zig");
const store = @import("store.zig");

const usage =
    \\Usage: insider-job-us [options]
    \\
    \\  --days N           Process the last N days up to today (default 5)
    \\  --from YYYY-MM-DD  First day to process (overrides --days)
    \\  --to YYYY-MM-DD    Last day to process (default today)
    \\  --limit N          Max filings per day (for testing)
    \\  --force            Re-process days already marked as done
    \\  --dry-run          Fetch and parse, but do not touch the database
    \\  --file PATH        Parse a local submission .txt and print it
    \\
;

const Options = struct {
    from: Date,
    to: Date,
    limit: ?usize = null,
    force: bool = false,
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

    if (opts.file) |path| return parseLocalFile(io, gpa, path);

    const user_agent = shared.envRequired(init.environ_map, "SEC_USER_AGENT");
    var client = edgar.client(gpa, io, user_agent);
    defer client.deinit();

    var conn: ?pg.Conn = null;
    if (!opts.dry_run) conn = try pg.Conn.connect(shared.envRequired(init.environ_map, "DATABASE_URL"));
    defer if (conn) |c| c.close();

    var totals: Stats = .{};
    const today = Date.today(io);
    var day = opts.from;
    while (day.order(opts.to) != .gt) : (day = day.addDays(1)) {
        if (day.isWeekend()) continue;
        var buf: [10]u8 = undefined;
        const iso = day.iso(&buf);

        if (conn) |c| if (!opts.force and try store.dayDone(c, iso)) {
            std.log.debug("{s}: already processed", .{iso});
            continue;
        };

        const stats = processDay(gpa, &client, conn, day, today, opts) catch |err| {
            std.log.err("{s}: {t}", .{ iso, err });
            totals.failed += 1;
            continue;
        };
        totals.add(stats);
    }

    std.log.info("done: {d} inserted, {d} already present, {d} failed", .{ totals.inserted, totals.skipped, totals.failed });
    if (totals.failed > 0) std.process.exit(1);
}

const Stats = struct {
    inserted: usize = 0,
    skipped: usize = 0,
    failed: usize = 0,

    fn add(self: *Stats, o: Stats) void {
        self.inserted += o.inserted;
        self.skipped += o.skipped;
        self.failed += o.failed;
    }
};

fn processDay(gpa: std.mem.Allocator, client: *shared.http.Client, conn: ?pg.Conn, day: Date, today: Date, opts: Options) !Stats {
    var buf: [10]u8 = undefined;
    const iso = day.iso(&buf);

    const index_url = try edgar.dailyIndexUrl(gpa, day);
    defer gpa.free(index_url);

    const index = client.get(gpa, index_url) catch |err| switch (err) {
        error.NotFound => {
            // Indexes are published the evening of the filing day. A missing
            // index for an older weekday means a market holiday.
            if (today.toEpochDays() - day.toEpochDays() > 3) {
                std.log.info("{s}: no index (holiday)", .{iso});
                if (conn) |c| try store.markDay(c, iso, "no_index", 0);
            } else {
                std.log.info("{s}: index not published yet", .{iso});
            }
            return .{};
        },
        else => return err,
    };
    defer gpa.free(index);

    const entries = try edgar.parseFormIndex(gpa, index);
    defer gpa.free(entries);
    const n = if (opts.limit) |l| @min(l, entries.len) else entries.len;
    std.log.info("{s}: {d} Form 4 filings", .{ iso, n });

    var stats: Stats = .{};
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();

    for (entries[0..n], 0..) |entry, i| {
        _ = arena_state.reset(.retain_capacity);
        const arena = arena_state.allocator();

        if (conn) |c| if (try store.filingExists(c, entry.accession())) {
            stats.skipped += 1;
            continue;
        };

        const url = try std.fmt.allocPrint(arena, edgar.base_url ++ "{s}", .{entry.path});
        const body = client.get(arena, url) catch |err| {
            std.log.warn("{s}: fetch failed: {t}", .{ url, err });
            stats.failed += 1;
            continue;
        };
        const filing = form4.parseSubmission(arena, body) catch |err| {
            // A handful of filings are malformed or paper-only; skip them.
            std.log.warn("{s}: parse failed: {t}", .{ url, err });
            continue;
        };

        if (conn) |c| {
            const res = store.saveFiling(c, filing, url) catch |err| {
                std.log.warn("{s}: save failed: {t}", .{ url, err });
                stats.failed += 1;
                continue;
            };
            switch (res) {
                .inserted => stats.inserted += 1,
                .duplicate => stats.skipped += 1,
            }
        } else {
            stats.inserted += 1;
            logFiling(filing);
        }

        if ((i + 1) % 100 == 0) std.log.info("{s}: {d}/{d}", .{ iso, i + 1, n });
    }

    // Only mark the day complete when nothing failed, so the next run retries.
    if (conn) |c| if (stats.failed == 0 and opts.limit == null) try store.markDay(c, iso, "done", stats.inserted + stats.skipped);

    std.log.info("{s}: inserted {d}, skipped {d}, failed {d}", .{ iso, stats.inserted, stats.skipped, stats.failed });
    return stats;
}

fn logFiling(f: form4.Filing) void {
    std.log.info("{s} {s} ({s}) owner={s}{s} txns={d}", .{
        f.accession,
        f.issuer_name,
        f.ticker orelse "-",
        f.owners[0].name,
        if (f.owners[0].is_officer) " [officer]" else if (f.owners[0].is_director) " [director]" else "",
        f.transactions.len,
    });
    for (f.transactions) |t| {
        if (t.is_derivative) continue;
        std.log.info("    {s} {s} {s} shares @ {s}", .{ t.trade_date orelse "?", t.code, t.shares orelse "?", t.price orelse "?" });
    }
}

fn parseLocalFile(io: std.Io, gpa: std.mem.Allocator, path: []const u8) !void {
    const data = try std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(32 * 1024 * 1024));
    defer gpa.free(data);
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    logFiling(try form4.parseSubmission(arena_state.allocator(), data));
}

fn parseArgs(arena: std.mem.Allocator, args: std.process.Args, io: std.Io) !Options {
    const argv = try args.toSlice(arena);
    const today = Date.today(io);
    var days: i64 = 5;
    var from: ?Date = null;
    var opts: Options = .{ .from = today, .to = today };

    var i: usize = 1;
    while (i < argv.len) : (i += 1) {
        const a = argv[i];
        if (std.mem.eql(u8, a, "--help") or std.mem.eql(u8, a, "-h")) {
            std.debug.print("{s}", .{usage});
            std.process.exit(0);
        } else if (std.mem.eql(u8, a, "--force")) {
            opts.force = true;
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
            } else if (std.mem.eql(u8, a, "--limit")) {
                opts.limit = try std.fmt.parseInt(usize, v, 10);
            } else if (std.mem.eql(u8, a, "--file")) {
                opts.file = v;
            } else return error.UnknownArgument;
        }
    }
    opts.from = from orelse opts.to.addDays(-days);
    return opts;
}

test {
    _ = @import("xml.zig");
    _ = @import("form4.zig");
    _ = @import("edgar.zig");
}
