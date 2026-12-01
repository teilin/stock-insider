//! Persists FI insider notices. Because FI revises and cancels notices
//! after publication and the export has no stable ids, each publication
//! day is replaced atomically: delete that day's SE filings, insert the
//! current ones.
const std = @import("std");
const shared = @import("shared");
const pg = shared.pg;
const fi = @import("fi.zig");

pub const market = "SE";
const tz = "Europe/Stockholm";

fn b(v: bool) pg.Param {
    return if (v) "true" else "false";
}

pub const DayResult = struct { notices: usize, transactions: usize, removed: usize };

pub fn replaceDay(conn: pg.Conn, arena: std.mem.Allocator, day: []const u8, notices: []const fi.Notice) !DayResult {
    try conn.exec("BEGIN", &.{});
    errdefer conn.exec("ROLLBACK", &.{}) catch {};

    var del = try conn.query(
        \\DELETE FROM filings
        \\WHERE market = $1
        \\  AND filed_at >= ($2::date)::timestamp AT TIME ZONE 'Europe/Stockholm'
        \\  AND filed_at <  ($2::date + 1)::timestamp AT TIME ZONE 'Europe/Stockholm'
    , &.{ market, day });
    const removed = del.affected();
    del.deinit();

    var txn_count: usize = 0;
    for (notices) |n| {
        const r = n.first();
        const company_id = try returningId(conn, arena,
            \\INSERT INTO companies (market, external_id, name)
            \\VALUES ($1, $2, $3)
            \\ON CONFLICT (market, external_id) DO UPDATE
            \\  SET name = EXCLUDED.name, updated_at = now()
            \\RETURNING id
        , &.{ market, r.lei, r.issuer });

        const insider_id = try returningId(conn, arena,
            \\INSERT INTO insiders (market, external_id, name)
            \\VALUES ($1, $2, $3)
            \\ON CONFLICT (market, external_id) DO UPDATE SET name = EXCLUDED.name
            \\RETURNING id
        , &.{ market, try fi.insiderKey(arena, r.pdmr), r.pdmr });

        const filed_at = try std.fmt.allocPrint(arena, "{s} " ++ tz, .{r.published});
        const url = try fi.searchUrl(arena, r.issuer, r.published[0..@min(10, r.published.len)]);
        const filing_id = try returningId(conn, arena,
            \\INSERT INTO filings (market, accession, company_id, form_type, filed_at, url)
            \\VALUES ($1, $2, $3::bigint, 'MAR19', $4::timestamptz, $5)
            \\ON CONFLICT (market, accession) DO UPDATE SET filed_at = EXCLUDED.filed_at
            \\RETURNING id
        , &.{ market, n.accession, company_id, filed_at, url });

        const role = try fi.roles(arena, r.position);
        try conn.exec(
            \\INSERT INTO filing_owners (filing_id, insider_id, is_director, is_officer, is_ten_pct_owner, is_other, officer_title)
            \\VALUES ($1::bigint, $2::bigint, $3::boolean, $4::boolean, false, $5::boolean, $6)
            \\ON CONFLICT DO NOTHING
        , &.{ filing_id, insider_id, b(role.is_director), b(role.is_officer), b(role.is_other), role.title });

        for (n.rows.items, 0..) |t, seq| {
            const m = fi.mapNature(t.nature, t.share_program);
            const seq_s = try std.fmt.allocPrint(arena, "{d}", .{seq});
            try conn.exec(
                \\INSERT INTO transactions (filing_id, seq, company_id, insider_id, security_title, trade_date, code,
                \\  acquired_disposed, shares, price, ownership, is_derivative, currency, venue, isin, by_associate, share_program)
                \\VALUES ($1::bigint, $2::int, $3::bigint, $4::bigint, $5, $6::date, $7,
                \\  $8, $9::numeric, $10::numeric, $11, $12::boolean, $13, $14, $15, $16::boolean, $17::boolean)
            , &.{
                filing_id,              seq_s,                        company_id,        insider_id,
                t.instrument_name,      t.trade_date,                 m.code,            m.acquired_disposed,
                t.volume,               t.price,                      if (t.associate) "I" else "D",
                b(fi.isDerivative(t.instrument_type)),                if (t.currency.len > 0) t.currency else "SEK",
                if (t.venue.len > 0) t.venue else null,               t.isin,            b(t.associate),
                b(t.share_program),
            });
            txn_count += 1;
        }
    }

    try conn.exec(
        \\INSERT INTO job_runs (market, run_date, status, filings) VALUES ($1, $2::date, 'done', $3::int)
        \\ON CONFLICT (market, run_date) DO UPDATE
        \\  SET status = EXCLUDED.status, filings = EXCLUDED.filings, finished_at = now()
    , &.{ market, day, try std.fmt.allocPrint(arena, "{d}", .{notices.len}) });

    try conn.exec("COMMIT", &.{});
    return .{ .notices = notices.len, .transactions = txn_count, .removed = removed };
}

fn returningId(conn: pg.Conn, arena: std.mem.Allocator, sql: []const u8, params: []const pg.Param) ![]const u8 {
    return (try conn.scalar(arena, sql, params)) orelse error.InsertFailed;
}
