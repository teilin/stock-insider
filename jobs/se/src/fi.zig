//! Finansinspektionen (FI) Insynsregistret: CSV export download and parsing.
//!
//! Under EU MAR article 19, persons discharging managerial responsibilities
//! (PDMRs) and their closely associated persons report trades to FI, which
//! publishes them in the insider register:
//! https://marknadssok.fi.se/Publiceringsklient/sv-SE/Search/Search?SearchFunctionType=Insyn
//!
//! The export is UTF-16LE, ';'-separated, with Swedish decimal commas, and
//! is capped at 1000 rows per request, so we query a few publication days at a
//! time and split the window when it hits the cap.
const std = @import("std");
const Allocator = std.mem.Allocator;
const shared = @import("shared");
const Date = shared.Date;

pub const base = "https://marknadssok.fi.se/Publiceringsklient/sv-SE/Search/Search?SearchFunctionType=Insyn";
pub const export_row_cap = 1000;

/// Export URL for every notice published between `from` and `to` (inclusive).
pub fn exportUrl(allocator: Allocator, from: Date, to: Date) ![]u8 {
    var b1: [10]u8 = undefined;
    var b2: [10]u8 = undefined;
    return std.fmt.allocPrint(allocator, base ++ "&Publiceringsdatum.From={s}&Publiceringsdatum.To={s}&button=export", .{ from.iso(&b1), to.iso(&b2) });
}

/// Human-facing search link for one issuer's notices on a publication day.
pub fn searchUrl(allocator: Allocator, issuer: []const u8, day: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(allocator, base ++ "&Utgivare=");
    for (issuer) |c| {
        if (std.ascii.isAlphanumeric(c) or c == '-' or c == '.' or c == '_') {
            try out.append(allocator, c);
        } else {
            var hex: [3]u8 = undefined;
            _ = std.fmt.bufPrint(&hex, "%{X:0>2}", .{c}) catch unreachable;
            try out.appendSlice(allocator, &hex);
        }
    }
    try out.print(allocator, "&Publiceringsdatum.From={s}&Publiceringsdatum.To={s}&button=search", .{ day, day });
    return out.toOwnedSlice(allocator);
}

pub const Row = struct {
    published: []const u8, // "2026-11-24 23:04:00" (Europe/Stockholm)
    issuer: []const u8,
    lei: []const u8,
    notifier: []const u8, // Anmälningsskyldig: the PDMR or the associate who traded
    pdmr: []const u8, // Person i ledande ställning
    position: []const u8, // Befattning (NBSPs normalised to spaces)
    associate: bool, // Närstående
    correction: bool,
    share_program: bool,
    nature: []const u8, // Karaktär: Förvärv, Avyttring, Tilldelning, ...
    instrument_type: []const u8,
    instrument_name: []const u8,
    isin: ?[]const u8,
    trade_date: ?[]const u8, // YYYY-MM-DD
    volume: ?[]const u8, // decimal with '.'
    unit: []const u8,
    price: ?[]const u8,
    currency: []const u8,
    venue: []const u8,
    status: []const u8, // Aktuell | Reviderad | Makulerad

    pub fn isCurrent(self: Row) bool {
        return std.mem.eql(u8, self.status, "Aktuell");
    }
};

const Col = enum {
    published,
    issuer,
    lei,
    notifier,
    pdmr,
    position,
    associate,
    correction,
    share_program,
    nature,
    instrument_type,
    instrument_name,
    isin,
    trade_date,
    volume,
    unit,
    price,
    currency,
    venue,
    status,
};

const header_names = [_]struct { Col, []const u8 }{
    .{ .published, "Publiceringsdatum" },
    .{ .issuer, "Emittent" },
    .{ .lei, "LEI-kod" },
    .{ .notifier, "Anmälningsskyldig" },
    .{ .pdmr, "Person i ledande ställning" },
    .{ .position, "Befattning" },
    .{ .associate, "Närstående" },
    .{ .correction, "Korrigering" },
    .{ .share_program, "Är kopplad till aktieprogram" },
    .{ .nature, "Karaktär" },
    .{ .instrument_type, "Instrumenttyp" },
    .{ .instrument_name, "Instrumentnamn" },
    .{ .isin, "ISIN" },
    .{ .trade_date, "Transaktionsdatum" },
    .{ .volume, "Volym" },
    .{ .unit, "Volymsenhet" },
    .{ .price, "Pris" },
    .{ .currency, "Valuta" },
    .{ .venue, "Handelsplats" },
    .{ .status, "Status" },
};

pub const ParseError = error{ MissingColumn, InvalidEncoding, OutOfMemory };

/// Parses a raw export (any encoding FI uses). Strings live in `arena`.
pub fn parseExport(arena: Allocator, raw: []const u8) ParseError![]Row {
    const text = shared.csv.toUtf8(arena, raw) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.InvalidEncoding,
    };
    var reader = shared.csv.Reader.init(arena, text, ';');

    const header = (reader.next() catch return error.OutOfMemory) orelse return &.{};
    var idx: [header_names.len]usize = undefined;
    for (header_names) |h| {
        const pos = for (header, 0..) |name, i| {
            if (std.mem.eql(u8, std.mem.trim(u8, name, " \xEF\xBB\xBF"), h[1])) break i;
        } else {
            std.log.err("FI export is missing column '{s}'", .{h[1]});
            return error.MissingColumn;
        };
        idx[@intFromEnum(h[0])] = pos;
    }

    var rows: std.ArrayList(Row) = .empty;
    while (reader.next() catch return error.OutOfMemory) |f| {
        if (f.len < header.len - 1) continue; // truncated line
        const get = struct {
            fn get(fields: []const []const u8, i: []const usize, c: Col) []const u8 {
                const p = i[@intFromEnum(c)];
                return if (p < fields.len) std.mem.trim(u8, fields[p], " ") else "";
            }
        }.get;
        try rows.append(arena, .{
            .published = get(f, &idx, .published),
            .issuer = get(f, &idx, .issuer),
            .lei = get(f, &idx, .lei),
            .notifier = get(f, &idx, .notifier),
            .pdmr = get(f, &idx, .pdmr),
            .position = try nbspToSpace(arena, get(f, &idx, .position)),
            .associate = yes(get(f, &idx, .associate)),
            .correction = yes(get(f, &idx, .correction)),
            .share_program = yes(get(f, &idx, .share_program)),
            .nature = get(f, &idx, .nature),
            .instrument_type = get(f, &idx, .instrument_type),
            .instrument_name = get(f, &idx, .instrument_name),
            .isin = nonEmpty(get(f, &idx, .isin)),
            .trade_date = date10(get(f, &idx, .trade_date)),
            .volume = try decimal(arena, get(f, &idx, .volume)),
            .unit = get(f, &idx, .unit),
            .price = try decimal(arena, get(f, &idx, .price)),
            .currency = get(f, &idx, .currency),
            .venue = get(f, &idx, .venue),
            .status = get(f, &idx, .status),
        });
    }
    return rows.items;
}

// ---- mapping to the shared (Form 4 style) transaction codes ---------------

pub const Mapped = struct {
    code: []const u8,
    acquired_disposed: ?[]const u8,
};

/// Maps FI "Karaktär" onto the codes used across markets.
/// Only 'P' (open-market purchase) counts towards the buying signal, so
/// subscriptions in share issues get their own code 'T', and anything tied
/// to an incentive programme becomes an award 'A'.
pub fn mapNature(nature: []const u8, share_program: bool) Mapped {
    const eq = std.ascii.eqlIgnoreCase;
    const has = containsIgnoreCase;
    if (has(nature, "Interntransaktion")) {
        return .{ .code = "J", .acquired_disposed = if (has(nature, "Förvärv")) "A" else "D" };
    }
    if (eq(nature, "Förvärv")) return .{ .code = if (share_program) "A" else "P", .acquired_disposed = "A" };
    if (eq(nature, "Avyttring")) return .{ .code = "S", .acquired_disposed = "D" };
    if (eq(nature, "Tilldelning")) return .{ .code = "A", .acquired_disposed = "A" };
    if (eq(nature, "Teckning")) return .{ .code = if (share_program) "A" else "T", .acquired_disposed = "A" };
    if (has(nature, "Inlösen")) return .{ .code = "D", .acquired_disposed = "D" };
    if (has(nature, "Arv")) return .{ .code = "W", .acquired_disposed = "A" };

    const ad: ?[]const u8 = if (has(nature, "ökning") or has(nature, "mottagen"))
        "A"
    else if (has(nature, "minskning") or has(nature, "lämnad"))
        "D"
    else
        null;
    if (has(nature, "Lösen")) return .{ .code = "M", .acquired_disposed = ad };
    if (has(nature, "Utbyte") or has(nature, "Konvertering")) return .{ .code = "C", .acquired_disposed = ad };
    if (has(nature, "Gåva")) return .{ .code = "G", .acquired_disposed = ad };
    return .{ .code = "J", .acquired_disposed = ad };
}

/// Shares and share-like receipts are non-derivative; everything else
/// (options, warrants, swaps, futures, bonds, convertibles) is derivative.
pub fn isDerivative(instrument_type: []const u8) bool {
    const t = instrument_type;
    return !(std.ascii.eqlIgnoreCase(t, "Aktie") or
        std.mem.startsWith(u8, t, "BTA") or
        std.mem.startsWith(u8, t, "BTU") or
        containsIgnoreCase(t, "Depåbevis") or
        containsIgnoreCase(t, "Fondandel"));
}

pub const Roles = struct {
    is_director: bool = false,
    is_officer: bool = false,
    is_other: bool = false,
    /// English title for display, e.g. "CEO, Chair of the Board".
    title: ?[]const u8 = null,
};

/// Translates the Swedish "Befattning" (may list several, comma-separated).
pub fn roles(arena: Allocator, position: []const u8) !Roles {
    var r: Roles = .{};
    var titles: std.ArrayList(u8) = .empty;
    var it = std.mem.splitScalar(u8, position, ',');
    while (it.next()) |raw| {
        const p = std.mem.trim(u8, raw, " ");
        if (p.len == 0) continue;
        const has = containsIgnoreCase;
        const title: ?[]const u8 = if (has(p, "Vice VD") or has(p, "vice verkställande"))
            "Deputy CEO"
        else if (has(p, "Verkställande direktör") or std.mem.eql(u8, p, "VD"))
            "CEO"
        else if (has(p, "finanschef") or has(p, "Ekonomichef") or has(p, "finansdirektör") or has(p, "CFO"))
            "CFO"
        else if (has(p, "Styrelseordförande"))
            "Chair of the Board"
        else if (has(p, "Annan ledande befattningshavare"))
            "Executive"
        else
            null;

        if (has(p, "VD") or has(p, "Verkställande") or has(p, "chef") or has(p, "finansdirektör") or has(p, "ledande befattningshavare")) r.is_officer = true;
        if (has(p, "Styrelse") or has(p, "styrelsen")) r.is_director = true;
        if (has(p, "Annan medlem")) r.is_other = true;

        if (title) |t| {
            if (titles.items.len > 0) try titles.appendSlice(arena, ", ");
            try titles.appendSlice(arena, t);
        }
    }
    if (!r.is_officer and !r.is_director and position.len > 0) r.is_other = true;
    r.title = if (titles.items.len > 0) titles.items else null;
    return r;
}

/// Stable insider identifier: FI publishes names only, so we key on a
/// normalised (lower-case, single-spaced) name.
pub fn insiderKey(arena: Allocator, name: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var it = std.mem.tokenizeAny(u8, name, " \t");
    while (it.next()) |w| {
        if (out.items.len > 0) try out.append(arena, ' ');
        for (w) |c| try out.append(arena, std.ascii.toLower(c));
    }
    // Lower-case the common Swedish capitals too (UTF-8 Å Ä Ö É).
    const pairs = [_][2][]const u8{ .{ "Å", "å" }, .{ "Ä", "ä" }, .{ "Ö", "ö" }, .{ "É", "é" }, .{ "Ü", "ü" } };
    var s: []const u8 = out.items;
    for (pairs) |p| s = try std.mem.replaceOwned(u8, arena, s, p[0], p[1]);
    return s;
}

// ---- grouping into notices (our "filings") --------------------------------

pub const Notice = struct {
    /// Synthetic accession: FI's export carries no notice id.
    accession: []const u8,
    rows: std.ArrayList(Row) = .empty,

    pub fn first(self: Notice) Row {
        return self.rows.items[0];
    }
};

/// Groups current rows by (published, LEI, notifier, PDMR) and drops
/// revised/cancelled rows.
pub fn groupNotices(arena: Allocator, rows: []const Row) ![]Notice {
    var notices: std.ArrayList(Notice) = .empty;
    var by_key: std.StringHashMapUnmanaged(usize) = .empty;
    for (rows) |r| {
        if (!r.isCurrent()) continue;
        const key = try std.fmt.allocPrint(arena, "{s}|{s}|{s}|{s}", .{ r.published, r.lei, r.notifier, r.pdmr });
        const gop = try by_key.getOrPut(arena, key);
        if (!gop.found_existing) {
            var digest: [32]u8 = undefined;
            std.crypto.hash.sha2.Sha256.hash(key, &digest, .{});
            const hex = std.fmt.bytesToHex(digest[0..10].*, .lower);
            gop.value_ptr.* = notices.items.len;
            try notices.append(arena, .{ .accession = try std.fmt.allocPrint(arena, "SE-{s}", .{&hex}) });
        }
        try notices.items[gop.value_ptr.*].rows.append(arena, r);
    }
    return notices.items;
}

// ---- helpers -------------------------------------------------------------

fn yes(s: []const u8) bool {
    return std.ascii.eqlIgnoreCase(s, "Ja");
}

fn nonEmpty(s: []const u8) ?[]const u8 {
    return if (s.len == 0) null else s;
}

fn date10(s: []const u8) ?[]const u8 {
    return if (s.len >= 10) s[0..10] else null;
}

fn containsIgnoreCase(haystack: []const u8, needle: []const u8) bool {
    return std.ascii.findIgnoreCase(haystack, needle) != null;
}

fn nbspToSpace(arena: Allocator, s: []const u8) ![]const u8 {
    if (std.mem.indexOf(u8, s, "\u{a0}") == null) return s;
    return std.mem.replaceOwned(u8, arena, s, "\u{a0}", " ");
}

/// "2 526 374,50" -> "2526374.50"; null if empty or not a number.
fn decimal(arena: Allocator, s: []const u8) !?[]const u8 {
    if (s.len == 0) return null;
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (c == ' ') continue;
        if (c == 0xC2 and i + 1 < s.len and s[i + 1] == 0xA0) {
            i += 1;
            continue;
        }
        try out.append(arena, if (c == ',') '.' else c);
    }
    for (out.items) |c| if (!(std.ascii.isDigit(c) or c == '.' or c == '-')) return null;
    _ = std.fmt.parseFloat(f64, out.items) catch return null;
    return out.items;
}

// ---- tests -----------------------------------------------------------------

test "parse sample export" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const rows = try parseExport(arena, @embedFile("testdata/insyn_2026-11-24.csv"));
    try std.testing.expect(rows.len > 10);
    const r = rows[1];
    try std.testing.expectEqualStrings("2026-11-24 23:04:00", r.published);
    try std.testing.expectEqualStrings("Obducat Aktiebolag", r.issuer);
    try std.testing.expectEqualStrings("5493005UBN5S7Y6ROI22", r.lei);
    try std.testing.expectEqualStrings("Patrik Lundström", r.pdmr);
    try std.testing.expectEqualStrings("Verkställande direktör (VD)", r.position);
    try std.testing.expect(r.associate);
    try std.testing.expectEqualStrings("Lösen ökning", r.nature);
    try std.testing.expectEqualStrings("60000.0", r.volume.?);
    try std.testing.expectEqualStrings("0.18", r.price.?);
    try std.testing.expectEqualStrings("2026-11-23", r.trade_date.?);
    try std.testing.expect(!isDerivative(r.instrument_type));
    try std.testing.expect(isDerivative(rows[0].instrument_type));

    const notices = try groupNotices(arena, rows);
    try std.testing.expect(notices.len > 0 and notices.len < rows.len);
    try std.testing.expectEqual(@as(usize, 2), notices[0].rows.items.len);
    try std.testing.expect(std.mem.startsWith(u8, notices[0].accession, "SE-"));
}

test "nature mapping" {
    try std.testing.expectEqualStrings("P", mapNature("Förvärv", false).code);
    try std.testing.expectEqualStrings("A", mapNature("Förvärv", true).code);
    try std.testing.expectEqualStrings("S", mapNature("Avyttring", false).code);
    try std.testing.expectEqualStrings("T", mapNature("Teckning", false).code);
    try std.testing.expectEqualStrings("J", mapNature("Interntransaktion – Förvärv", false).code);
    const m = mapNature("Lösen minskning", false);
    try std.testing.expectEqualStrings("M", m.code);
    try std.testing.expectEqualStrings("D", m.acquired_disposed.?);
}

test "roles" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const ceo = try roles(a, "Verkställande direktör (VD), Styrelseledamot");
    try std.testing.expect(ceo.is_officer and ceo.is_director);
    try std.testing.expectEqualStrings("CEO", ceo.title.?);
    const chair = try roles(a, "Styrelseordförande");
    try std.testing.expect(chair.is_director and !chair.is_officer);
    try std.testing.expectEqualStrings("Chair of the Board", chair.title.?);
    const cfo = try roles(a, "Ekonomichef/finanschef/finansdirektör");
    try std.testing.expectEqualStrings("CFO", cfo.title.?);
    const deputy = try roles(a, "Vice VD");
    try std.testing.expectEqualStrings("Deputy CEO", deputy.title.?);
    try std.testing.expectEqualStrings("anna åberg", try insiderKey(a, "  Anna   Åberg "));
}
