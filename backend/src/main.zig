//! Stock insider API.
//!
//! Read-only JSON API over the insider-trading database populated by the
//! market jobs. Every endpoint's JSON is produced by Postgres.
//!
//! Environment:
//!   DATABASE_URL   libpq connection string (required)
//!   PORT           listen port (default 8080)
//!   BIND_ADDRESS   listen address (default 0.0.0.0)
//!   DB_POOL_SIZE   number of Postgres connections (default 8)
//!   CORS_ORIGIN    value for Access-Control-Allow-Origin (optional)
//!
//! Endpoints (all GET):
//!   /api/health
//!   /api/stats
//!   /api/markets
//!   /api/top-buys?market=US&days=30&min_value=0&min_buyers=1&limit=50
//!   /api/transactions?market=US&code=P&company_id=&insider_id=&days=&min_value=&limit=100&offset=0&derivative=false
//!   /api/companies/{id}
//!   /api/insiders/{id}
//!   /api/search?q=
const std = @import("std");
const Io = std.Io;
const shared = @import("shared");
const pg = shared.pg;
const queries = @import("queries.zig");
const Target = @import("http_util.zig").Target;

const Context = struct {
    io: Io,
    pool: *pg.Pool,
    cors_origin: ?[]const u8,
};

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const gpa = init.gpa;
    const env = init.environ_map;

    const database_url = shared.envRequired(env, "DATABASE_URL");
    const port = std.fmt.parseInt(u16, shared.env(env, "PORT", "8080"), 10) catch {
        std.log.err("PORT must be a number", .{});
        std.process.exit(2);
    };
    const bind = shared.env(env, "BIND_ADDRESS", "0.0.0.0");
    const pool_size = std.fmt.parseInt(usize, shared.env(env, "DB_POOL_SIZE", "8"), 10) catch 8;

    var pool = try connectWithRetry(gpa, io, database_url, pool_size);
    defer pool.deinit(gpa);

    var ctx: Context = .{ .io = io, .pool = &pool, .cors_origin = env.get("CORS_ORIGIN") };

    const address = try Io.net.IpAddress.parse(bind, port);
    var server = try address.listen(io, .{ .reuse_address = true });
    std.log.info("listening on {s}:{d} (db pool {d})", .{ bind, port, pool_size });

    var group: Io.Group = .init;
    defer group.cancel(io);
    while (true) {
        const stream = server.accept(io) catch |err| {
            std.log.err("accept: {t}", .{err});
            continue;
        };
        group.concurrent(io, handleConnection, .{ &ctx, stream }) catch {
            // No spare thread: serve inline rather than dropping the client.
            handleConnection(&ctx, stream);
        };
    }
}

/// The database container may still be starting; retry for ~60s.
fn connectWithRetry(gpa: std.mem.Allocator, io: Io, url: []const u8, size: usize) !pg.Pool {
    var attempt: usize = 0;
    while (true) : (attempt += 1) {
        return pg.Pool.init(gpa, io, url, size) catch |err| {
            if (attempt >= 30) return err;
            std.log.warn("database not ready ({t}), retrying...", .{err});
            io.sleep(.fromSeconds(2), .awake) catch {};
            continue;
        };
    }
}

fn handleConnection(ctx: *Context, stream: Io.net.Stream) void {
    const io = ctx.io;
    defer stream.close(io);

    var recv_buffer: [8192]u8 = undefined;
    var send_buffer: [8192]u8 = undefined;
    var conn_reader = stream.reader(io, &recv_buffer);
    var conn_writer = stream.writer(io, &send_buffer);
    var server = std.http.Server.init(&conn_reader.interface, &conn_writer.interface);

    while (server.reader.state == .ready) {
        var request = server.receiveHead() catch |err| switch (err) {
            error.HttpConnectionClosing => return,
            else => {
                std.log.debug("closing connection: {t}", .{err});
                return;
            },
        };
        const start = Io.Timestamp.now(io, .awake);
        const status = serve(ctx, &request) catch |err| {
            std.log.err("{s}: {t}", .{ request.head.target, err });
            return;
        };
        const ms = start.durationTo(Io.Timestamp.now(io, .awake)).toMilliseconds();
        std.log.info("{s} {s} {d} {d}ms", .{ @tagName(request.head.method), request.head.target, @intFromEnum(status), ms });
    }
}

const Response = struct {
    status: std.http.Status = .ok,
    body: []const u8,
};

fn serve(ctx: *Context, req: *std.http.Server.Request) !std.http.Status {
    if (req.head.method == .OPTIONS) {
        try send(ctx, req, .{ .status = .no_content, .body = "" });
        return .no_content;
    }
    if (req.head.method != .GET and req.head.method != .HEAD) {
        try send(ctx, req, .{ .status = .method_not_allowed, .body = "{\"error\":\"method not allowed\"}" });
        return .method_not_allowed;
    }

    const target = Target.parse(req.head.target);
    const path = target.path;

    if (std.mem.eql(u8, path, "/api/health")) {
        try send(ctx, req, .{ .body = "{\"ok\":true}" });
        return .ok;
    }

    const conn = ctx.pool.acquire() catch {
        try send(ctx, req, .{ .status = .service_unavailable, .body = "{\"error\":\"database unavailable\"}" });
        return .service_unavailable;
    };
    defer ctx.pool.release(conn);

    const result: Route = route(conn, path, target) catch |err| switch (err) {
        error.BadRequest => .{ .bad_request = {} },
        error.QueryFailed, error.TooManyParams, error.OutOfMemory, error.ConnectFailed => .{ .server_error = {} },
    };

    switch (result) {
        .json => |r| {
            var res = r;
            defer res.deinit();
            const body = if (res.rows() > 0) res.get(0, 0) else null;
            if (body) |b| {
                try send(ctx, req, .{ .body = b });
                return .ok;
            }
            try send(ctx, req, .{ .status = .not_found, .body = "{\"error\":\"not found\"}" });
            return .not_found;
        },
        .not_found => {
            try send(ctx, req, .{ .status = .not_found, .body = "{\"error\":\"not found\"}" });
            return .not_found;
        },
        .bad_request => {
            try send(ctx, req, .{ .status = .bad_request, .body = "{\"error\":\"invalid parameters\"}" });
            return .bad_request;
        },
        .server_error => {
            try send(ctx, req, .{ .status = .internal_server_error, .body = "{\"error\":\"internal error\"}" });
            return .internal_server_error;
        },
    }
}

const Route = union(enum) {
    json: pg.Result,
    not_found,
    bad_request,
    server_error,
};

const RouteError = error{BadRequest} || pg.Error;

fn route(conn: pg.Conn, path: []const u8, t: Target) RouteError!Route {
    var b: [9][256]u8 = undefined;

    if (std.mem.eql(u8, path, "/api/stats")) {
        return .{ .json = try conn.query(queries.stats, &.{}) };
    }

    if (std.mem.eql(u8, path, "/api/markets")) {
        return .{ .json = try conn.query(queries.markets, &.{}) };
    }

    if (std.mem.eql(u8, path, "/api/top-buys")) {
        return .{ .json = try conn.query(queries.top_buys, &.{
            try market(t.param("market", &b[0]) orelse "US"),
            try int(t.param("days", &b[1]) orelse "30", 1, 3650),
            try decimal(t.param("min_value", &b[2]) orelse "0"),
            try int(t.param("min_buyers", &b[3]) orelse "1", 1, 1000),
            try int(t.param("limit", &b[4]) orelse "50", 1, 500),
        }) };
    }

    if (std.mem.eql(u8, path, "/api/transactions")) {
        const code = t.param("code", &b[1]);
        if (code) |c| if (c.len != 1 or !std.ascii.isAlphabetic(c[0])) return error.BadRequest;
        const derivative = t.param("derivative", &b[7]) orelse "false";
        return .{ .json = try conn.query(queries.transactions, &.{
            if (t.param("market", &b[0])) |m| try market(m) else null,
            code,
            if (t.param("company_id", &b[2])) |v| try int(v, 1, std.math.maxInt(i64)) else null,
            if (t.param("insider_id", &b[3])) |v| try int(v, 1, std.math.maxInt(i64)) else null,
            if (t.param("days", &b[4])) |v| try int(v, 1, 36500) else null,
            if (t.param("min_value", &b[5])) |v| try decimal(v) else null,
            try int(t.param("limit", &b[6]) orelse "100", 1, 1000),
            try int(t.param("offset", &b[8]) orelse "0", 0, 1_000_000),
            if (std.mem.eql(u8, derivative, "true")) "true" else "false",
        }) };
    }

    if (std.mem.eql(u8, path, "/api/search")) {
        const q = t.param("q", &b[0]) orelse return .bad_request;
        if (q.len < 1 or q.len > 100) return error.BadRequest;
        return .{ .json = try conn.query(queries.search, &.{q}) };
    }

    if (std.mem.startsWith(u8, path, "/api/companies/")) {
        const id = try int(path["/api/companies/".len..], 1, std.math.maxInt(i64));
        return .{ .json = try conn.query(queries.company, &.{id}) };
    }

    if (std.mem.startsWith(u8, path, "/api/insiders/")) {
        const id = try int(path["/api/insiders/".len..], 1, std.math.maxInt(i64));
        return .{ .json = try conn.query(queries.insider, &.{id}) };
    }

    return .not_found;
}

/// Validates an integer parameter; returns the original text for binding.
fn int(v: []const u8, min: i64, max: i64) error{BadRequest}![]const u8 {
    const n = std.fmt.parseInt(i64, v, 10) catch return error.BadRequest;
    if (n < min or n > max) return error.BadRequest;
    return v;
}

fn decimal(v: []const u8) error{BadRequest}![]const u8 {
    const n = std.fmt.parseFloat(f64, v) catch return error.BadRequest;
    if (!std.math.isFinite(n) or n < 0) return error.BadRequest;
    for (v) |c| if (!std.ascii.isDigit(c) and c != '.') return error.BadRequest;
    return v;
}

fn market(v: []const u8) error{BadRequest}![]const u8 {
    if (v.len != 2) return error.BadRequest;
    for (v) |c| if (!std.ascii.isUpper(c)) return error.BadRequest;
    return v;
}

fn send(ctx: *Context, req: *std.http.Server.Request, res: Response) !void {
    var headers: [5]std.http.Header = undefined;
    var n: usize = 0;
    headers[n] = .{ .name = "content-type", .value = "application/json" };
    n += 1;
    headers[n] = .{ .name = "cache-control", .value = "public, max-age=60" };
    n += 1;
    if (ctx.cors_origin) |origin| {
        headers[n] = .{ .name = "access-control-allow-origin", .value = origin };
        n += 1;
        headers[n] = .{ .name = "access-control-allow-methods", .value = "GET, OPTIONS" };
        n += 1;
    }
    try req.respond(res.body, .{ .status = res.status, .extra_headers = headers[0..n] });
}

test {
    _ = @import("http_util.zig");
}
