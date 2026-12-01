//! Persists parsed Form 4 filings into the shared schema.
const std = @import("std");
const shared = @import("shared");
const pg = shared.pg;
const form4 = @import("form4.zig");

pub const market = "US";

pub const SaveResult = enum { inserted, duplicate };

fn b(v: bool) pg.Param {
    return if (v) "true" else "false";
}

pub fn filingExists(conn: pg.Conn, accession: []const u8) !bool {
    var r = try conn.query("SELECT 1 FROM filings WHERE market = $1 AND accession = $2", &.{ market, accession });
    defer r.deinit();
    return r.rows() > 0;
}

/// Inserts a filing with its owners and transactions in one transaction.
pub fn saveFiling(conn: pg.Conn, f: form4.Filing, url: []const u8) !SaveResult {
    try conn.exec("BEGIN", &.{});
    errdefer conn.exec("ROLLBACK", &.{}) catch {};

    var id_buf: [3][24]u8 = undefined;

    const company_id = try returningId(conn, &id_buf[0],
        \\INSERT INTO companies (market, external_id, name, ticker)
        \\VALUES ($1, $2, $3, upper($4))
        \\ON CONFLICT (market, external_id) DO UPDATE
        \\  SET name = EXCLUDED.name,
        \\      ticker = COALESCE(EXCLUDED.ticker, companies.ticker),
        \\      updated_at = now()
        \\RETURNING id
    , &.{ market, f.issuer_cik, f.issuer_name, f.ticker }) orelse return error.InsertFailed;

    const filing_id = try returningId(conn, &id_buf[1],
        \\INSERT INTO filings (market, accession, company_id, form_type, filed_at, period_of_report, url, is_10b5_1)
        \\VALUES ($1, $2, $3::bigint, $4, $5::timestamptz, $6::date, $7, $8::boolean)
        \\ON CONFLICT (market, accession) DO NOTHING
        \\RETURNING id
    , &.{ market, f.accession, company_id, f.form_type, f.filed_at, f.period_of_report, url, b(f.is_10b5_1) }) orelse {
        try conn.exec("ROLLBACK", &.{});
        return .duplicate;
    };

    var primary_insider: []const u8 = "";
    for (f.owners, 0..) |o, i| {
        var buf: [24]u8 = undefined;
        const insider_id = try returningId(conn, &buf,
            \\INSERT INTO insiders (market, external_id, name)
            \\VALUES ($1, $2, $3)
            \\ON CONFLICT (market, external_id) DO UPDATE SET name = EXCLUDED.name
            \\RETURNING id
        , &.{ market, o.cik, o.name }) orelse return error.InsertFailed;
        if (i == 0) {
            @memcpy(id_buf[2][0..insider_id.len], insider_id);
            primary_insider = id_buf[2][0..insider_id.len];
        }
        try conn.exec(
            \\INSERT INTO filing_owners (filing_id, insider_id, is_director, is_officer, is_ten_pct_owner, is_other, officer_title)
            \\VALUES ($1::bigint, $2::bigint, $3::boolean, $4::boolean, $5::boolean, $6::boolean, $7)
            \\ON CONFLICT DO NOTHING
        , &.{ filing_id, insider_id, b(o.is_director), b(o.is_officer), b(o.is_ten_pct_owner), b(o.is_other), o.officer_title });
    }

    for (f.transactions, 0..) |t, seq| {
        var seq_buf: [12]u8 = undefined;
        const seq_s = std.fmt.bufPrint(&seq_buf, "{d}", .{seq}) catch unreachable;
        try conn.exec(
            \\INSERT INTO transactions (filing_id, seq, company_id, insider_id, security_title, trade_date, code,
            \\  acquired_disposed, shares, price, shares_after, ownership, is_derivative)
            \\VALUES ($1::bigint, $2::int, $3::bigint, $4::bigint, $5, $6::date, $7,
            \\  $8, $9::numeric, $10::numeric, $11::numeric, $12, $13::boolean)
        , &.{
            filing_id,       seq_s,          company_id,     primary_insider, t.security_title,
            t.trade_date,    t.code,         first(t.acquired_disposed),     t.shares,
            t.price,         t.shares_after, first(t.ownership),             b(t.is_derivative),
        });
    }

    try conn.exec("COMMIT", &.{});
    return .inserted;
}

pub fn dayDone(conn: pg.Conn, day: []const u8) !bool {
    var r = try conn.query("SELECT 1 FROM job_runs WHERE market = $1 AND run_date = $2::date", &.{ market, day });
    defer r.deinit();
    return r.rows() > 0;
}

pub fn markDay(conn: pg.Conn, day: []const u8, status: []const u8, filings: usize) !void {
    var buf: [20]u8 = undefined;
    const n = std.fmt.bufPrint(&buf, "{d}", .{filings}) catch unreachable;
    try conn.exec(
        \\INSERT INTO job_runs (market, run_date, status, filings) VALUES ($1, $2::date, $3, $4::int)
        \\ON CONFLICT (market, run_date) DO UPDATE
        \\  SET status = EXCLUDED.status, filings = EXCLUDED.filings, finished_at = now()
    , &.{ market, day, status, n });
}

/// Single-character columns: keep only the first byte ("D", "A", "I").
fn first(v: ?[]const u8) pg.Param {
    const s = v orelse return null;
    return if (s.len == 0) null else s[0..1];
}

/// Runs an INSERT ... RETURNING id and copies the id into `buf`.
fn returningId(conn: pg.Conn, buf: *[24]u8, sql: []const u8, params: []const pg.Param) !?[]const u8 {
    var r = try conn.query(sql, params);
    defer r.deinit();
    if (r.rows() == 0) return null;
    const v = r.get(0, 0) orelse return null;
    @memcpy(buf[0..v.len], v);
    return buf[0..v.len];
}
