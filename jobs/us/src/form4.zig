//! Extracts insider transactions from an SEC Form 4 submission
//! (the full `.txt` submission file served by EDGAR).
const std = @import("std");
const Allocator = std.mem.Allocator;
const xml = @import("xml.zig");

pub const Owner = struct {
    cik: []const u8,
    name: []const u8,
    is_director: bool,
    is_officer: bool,
    is_ten_pct_owner: bool,
    is_other: bool,
    officer_title: ?[]const u8,
};

pub const Transaction = struct {
    security_title: ?[]const u8,
    trade_date: ?[]const u8, // YYYY-MM-DD
    code: []const u8,
    acquired_disposed: ?[]const u8,
    shares: ?[]const u8, // kept as decimal text; Postgres parses NUMERIC
    price: ?[]const u8,
    shares_after: ?[]const u8,
    ownership: ?[]const u8,
    is_derivative: bool,
};

pub const Filing = struct {
    accession: []const u8,
    form_type: []const u8,
    /// Acceptance timestamp in ISO-8601 (America/New_York), e.g. 2026-11-24T18:58:26-05:00
    filed_at: ?[]const u8,
    period_of_report: ?[]const u8,
    issuer_cik: []const u8,
    issuer_name: []const u8,
    ticker: ?[]const u8,
    is_10b5_1: bool,
    owners: []Owner,
    transactions: []Transaction,
};

pub const ParseError = error{ MissingXml, MissingIssuer, NoOwners, InvalidXml, OutOfMemory };

/// Parses the full submission text. Strings point into `submission` or `arena`.
pub fn parseSubmission(arena: Allocator, submission: []const u8) ParseError!Filing {
    const xml_start_tag = std.mem.indexOf(u8, submission, "<XML>") orelse return error.MissingXml;
    const xml_end = std.mem.indexOfPos(u8, submission, xml_start_tag, "</XML>") orelse return error.MissingXml;
    const doc = try xml.parse(arena, submission[xml_start_tag + 5 .. xml_end]);

    const accession = headerValue(submission, "ACCESSION NUMBER:") orelse "";
    const form_type = doc.textAt("documentType") orelse headerValue(submission, "CONFORMED SUBMISSION TYPE:") orelse "4";

    const issuer_cik_raw = doc.textAt("issuer/issuerCik") orelse return error.MissingIssuer;
    const issuer_name = doc.textAt("issuer/issuerName") orelse return error.MissingIssuer;

    var owners: std.ArrayList(Owner) = .empty;
    var oit = doc.childrenNamed("reportingOwner");
    while (oit.next()) |o| {
        const cik = o.textAt("reportingOwnerId/rptOwnerCik") orelse continue;
        try owners.append(arena, .{
            .cik = stripZeros(cik),
            .name = o.textAt("reportingOwnerId/rptOwnerName") orelse cik,
            .is_director = flag(o.textAt("reportingOwnerRelationship/isDirector")),
            .is_officer = flag(o.textAt("reportingOwnerRelationship/isOfficer")),
            .is_ten_pct_owner = flag(o.textAt("reportingOwnerRelationship/isTenPercentOwner")),
            .is_other = flag(o.textAt("reportingOwnerRelationship/isOther")),
            .officer_title = o.textAt("reportingOwnerRelationship/officerTitle"),
        });
    }
    if (owners.items.len == 0) return error.NoOwners;

    var txns: std.ArrayList(Transaction) = .empty;
    if (doc.child("nonDerivativeTable")) |t| try collect(arena, &txns, t, "nonDerivativeTransaction", false);
    if (doc.child("derivativeTable")) |t| try collect(arena, &txns, t, "derivativeTransaction", true);

    var ticker = doc.textAt("issuer/issuerTradingSymbol");
    if (ticker) |tk| {
        if (std.ascii.eqlIgnoreCase(tk, "none") or std.ascii.eqlIgnoreCase(tk, "n/a")) ticker = null;
    }

    return .{
        .accession = accession,
        .form_type = form_type,
        .filed_at = try acceptanceIso(arena, submission),
        .period_of_report = doc.textAt("periodOfReport"),
        .issuer_cik = stripZeros(issuer_cik_raw),
        .issuer_name = issuer_name,
        .ticker = ticker,
        .is_10b5_1 = flag(doc.textAt("aff10b5One")),
        .owners = owners.items,
        .transactions = txns.items,
    };
}

fn collect(arena: Allocator, out: *std.ArrayList(Transaction), table: *const xml.Node, name: []const u8, derivative: bool) !void {
    var it = table.childrenNamed(name);
    while (it.next()) |t| {
        const code = t.textAt("transactionCoding/transactionCode") orelse continue;
        try out.append(arena, .{
            .security_title = t.textAt("securityTitle/value"),
            .trade_date = date10(t.textAt("transactionDate/value")),
            .code = code,
            .acquired_disposed = t.textAt("transactionAmounts/transactionAcquiredDisposedCode/value"),
            .shares = number(t.textAt("transactionAmounts/transactionShares/value")),
            .price = number(t.textAt("transactionAmounts/transactionPricePerShare/value")),
            .shares_after = number(t.textAt("postTransactionAmounts/sharesOwnedFollowingTransaction/value")),
            .ownership = t.textAt("ownershipNature/directOrIndirectOwnership/value"),
            .is_derivative = derivative,
        });
    }
}

/// Reads a `KEY:\tvalue` line from the SGML header.
fn headerValue(submission: []const u8, key: []const u8) ?[]const u8 {
    const header_end = std.mem.indexOf(u8, submission, "</SEC-HEADER>") orelse @min(submission.len, 8192);
    const idx = std.mem.indexOf(u8, submission[0..header_end], key) orelse return null;
    const line_end = std.mem.indexOfScalarPos(u8, submission, idx, '\n') orelse submission.len;
    const v = std.mem.trim(u8, submission[idx + key.len .. line_end], " \t\r");
    return if (v.len == 0) null else v;
}

/// "<ACCEPTANCE-DATETIME>20261124185826" -> "2026-11-24T18:58:26 America/New_York"
fn acceptanceIso(arena: Allocator, submission: []const u8) !?[]const u8 {
    const tag = "<ACCEPTANCE-DATETIME>";
    const idx = std.mem.indexOf(u8, submission[0..@min(submission.len, 4096)], tag) orelse return null;
    const s = submission[idx + tag.len ..];
    if (s.len < 14) return null;
    for (s[0..14]) |c| if (!std.ascii.isDigit(c)) return null;
    return try std.fmt.allocPrint(arena, "{s}-{s}-{s} {s}:{s}:{s} America/New_York", .{
        s[0..4], s[4..6], s[6..8], s[8..10], s[10..12], s[12..14],
    });
}

fn flag(v: ?[]const u8) bool {
    const s = v orelse return false;
    return std.mem.eql(u8, s, "1") or std.ascii.eqlIgnoreCase(s, "true");
}

fn stripZeros(s: []const u8) []const u8 {
    const t = std.mem.trimStart(u8, s, "0");
    return if (t.len == 0) "0" else t;
}

/// Some filers append a timezone (2026-11-20-05:00); keep the date part.
fn date10(v: ?[]const u8) ?[]const u8 {
    const s = v orelse return null;
    if (s.len < 10) return null;
    return s[0..10];
}

/// Returns the value only if it looks like a plain decimal number,
/// so Postgres never rejects the insert because of a stray footnote.
fn number(v: ?[]const u8) ?[]const u8 {
    const s = v orelse return null;
    _ = std.fmt.parseFloat(f64, s) catch return null;
    for (s) |c| if (!(std.ascii.isDigit(c) or c == '.' or c == '-')) return null;
    return s;
}

test "parse sample form 4" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const f = try parseSubmission(arena_state.allocator(), @embedFile("testdata/form4_sample.txt"));
    try std.testing.expectEqualStrings("0001610717-26-000466", f.accession);
    try std.testing.expectEqualStrings("1770787", f.issuer_cik);
    try std.testing.expectEqualStrings("TXG", f.ticker.?);
    try std.testing.expectEqualStrings("2026-11-24 18:58:26 America/New_York", f.filed_at.?);
    try std.testing.expect(f.is_10b5_1);
    try std.testing.expectEqual(@as(usize, 1), f.owners.len);
    try std.testing.expect(f.owners[0].is_director);
    try std.testing.expectEqualStrings("2030916", f.owners[0].cik);
    try std.testing.expect(f.transactions.len >= 3);
    try std.testing.expectEqualStrings("S", f.transactions[0].code);
    try std.testing.expectEqualStrings("4000", f.transactions[0].shares.?);
    try std.testing.expectEqualStrings("55.77", f.transactions[0].price.?);
    try std.testing.expectEqualStrings("2026-11-20", f.transactions[0].trade_date.?);
}
