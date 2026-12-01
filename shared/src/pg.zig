//! Minimal PostgreSQL client built on libpq.
//!
//! Only the text protocol is used: every parameter is sent as text and
//! every value comes back as text. Cast in SQL (`$1::bigint`) where needed.
const std = @import("std");

const PGconn = opaque {};
const PGresult = opaque {};

extern "pq" fn PQconnectdb(conninfo: [*:0]const u8) ?*PGconn;
extern "pq" fn PQfinish(conn: *PGconn) void;
extern "pq" fn PQreset(conn: *PGconn) void;
extern "pq" fn PQstatus(conn: *const PGconn) c_int;
extern "pq" fn PQerrorMessage(conn: *const PGconn) [*:0]const u8;
extern "pq" fn PQexecParams(
    conn: *PGconn,
    command: [*:0]const u8,
    n_params: c_int,
    param_types: ?[*]const c_uint,
    param_values: ?[*]const ?[*:0]const u8,
    param_lengths: ?[*]const c_int,
    param_formats: ?[*]const c_int,
    result_format: c_int,
) ?*PGresult;
extern "pq" fn PQresultStatus(res: *const PGresult) c_int;
extern "pq" fn PQresultErrorMessage(res: *const PGresult) [*:0]const u8;
extern "pq" fn PQclear(res: *PGresult) void;
extern "pq" fn PQntuples(res: *const PGresult) c_int;
extern "pq" fn PQnfields(res: *const PGresult) c_int;
extern "pq" fn PQfname(res: *const PGresult, col: c_int) ?[*:0]const u8;
extern "pq" fn PQgetvalue(res: *const PGresult, row: c_int, col: c_int) [*:0]const u8;
extern "pq" fn PQgetlength(res: *const PGresult, row: c_int, col: c_int) c_int;
extern "pq" fn PQgetisnull(res: *const PGresult, row: c_int, col: c_int) c_int;
extern "pq" fn PQcmdTuples(res: *PGresult) [*:0]const u8;

const CONNECTION_OK = 0;
const PGRES_EMPTY_QUERY = 0;
const PGRES_COMMAND_OK = 1;
const PGRES_TUPLES_OK = 2;

pub const Error = error{ ConnectFailed, QueryFailed, OutOfMemory, TooManyParams };

/// A value bound to a query parameter. `null` is SQL NULL.
pub const Param = ?[]const u8;

pub const Conn = struct {
    raw: *PGconn,

    pub fn connect(conninfo: []const u8) Error!Conn {
        var buf: [1024]u8 = undefined;
        if (conninfo.len >= buf.len) return error.ConnectFailed;
        @memcpy(buf[0..conninfo.len], conninfo);
        buf[conninfo.len] = 0;
        const raw = PQconnectdb(buf[0..conninfo.len :0]) orelse return error.OutOfMemory;
        if (PQstatus(raw) != CONNECTION_OK) {
            std.log.err("postgres connect failed: {s}", .{std.mem.span(PQerrorMessage(raw))});
            PQfinish(raw);
            return error.ConnectFailed;
        }
        return .{ .raw = raw };
    }

    pub fn close(self: Conn) void {
        PQfinish(self.raw);
    }

    pub fn isOk(self: Conn) bool {
        return PQstatus(self.raw) == CONNECTION_OK;
    }

    /// Re-establishes a broken connection. Returns false if still broken.
    pub fn reset(self: Conn) bool {
        PQreset(self.raw);
        return self.isOk();
    }

    /// Executes `sql` with positional parameters ($1, $2, ...).
    /// The caller owns the returned result and must call `deinit`.
    pub fn query(self: Conn, sql: []const u8, params: []const Param) Error!Result {
        const max_params = 64;
        if (params.len > max_params) return error.TooManyParams;

        // libpq wants NUL-terminated strings; copy everything into one
        // stack/heap buffer to avoid an allocation per parameter.
        var total: usize = sql.len + 1;
        for (params) |p| if (p) |v| {
            total += v.len + 1;
        };
        var stack_buf: [16 * 1024]u8 = undefined;
        var fba = std.heap.FixedBufferAllocator.init(&stack_buf);
        const alloc = if (total <= stack_buf.len) fba.allocator() else std.heap.c_allocator;
        const storage = try alloc.alloc(u8, total);
        defer if (total > stack_buf.len) alloc.free(storage);

        var off: usize = 0;
        @memcpy(storage[0..sql.len], sql);
        storage[sql.len] = 0;
        const sql_z: [*:0]const u8 = storage[0..sql.len :0];
        off = sql.len + 1;

        var values: [max_params]?[*:0]const u8 = undefined;
        for (params, 0..) |p, i| {
            if (p) |v| {
                @memcpy(storage[off..][0..v.len], v);
                storage[off + v.len] = 0;
                values[i] = storage[off..][0..v.len :0];
                off += v.len + 1;
            } else values[i] = null;
        }

        const res = PQexecParams(self.raw, sql_z, @intCast(params.len), null, &values, null, null, 0) orelse {
            std.log.err("postgres: {s}", .{std.mem.span(PQerrorMessage(self.raw))});
            return error.QueryFailed;
        };
        const status = PQresultStatus(res);
        if (status != PGRES_COMMAND_OK and status != PGRES_TUPLES_OK and status != PGRES_EMPTY_QUERY) {
            std.log.err("postgres: {s}", .{std.mem.span(PQresultErrorMessage(res))});
            PQclear(res);
            return error.QueryFailed;
        }
        return .{ .raw = res };
    }

    /// Executes a statement and discards its result.
    pub fn exec(self: Conn, sql: []const u8, params: []const Param) Error!void {
        var r = try self.query(sql, params);
        r.deinit();
    }

    /// Runs a query returning a single value (first column of first row)
    /// and copies it into `allocator`. Returns null for no rows or NULL.
    pub fn scalar(self: Conn, allocator: std.mem.Allocator, sql: []const u8, params: []const Param) Error!?[]u8 {
        var r = try self.query(sql, params);
        defer r.deinit();
        if (r.rows() == 0) return null;
        const v = r.get(0, 0) orelse return null;
        return try allocator.dupe(u8, v);
    }

    /// Like `scalar` but parses the value as an integer.
    pub fn scalarInt(self: Conn, comptime T: type, sql: []const u8, params: []const Param) Error!?T {
        var r = try self.query(sql, params);
        defer r.deinit();
        if (r.rows() == 0) return null;
        const v = r.get(0, 0) orelse return null;
        return std.fmt.parseInt(T, v, 10) catch return error.QueryFailed;
    }
};

pub const Result = struct {
    raw: *PGresult,

    pub fn deinit(self: *Result) void {
        PQclear(self.raw);
    }

    pub fn rows(self: Result) usize {
        return @intCast(PQntuples(self.raw));
    }

    pub fn cols(self: Result) usize {
        return @intCast(PQnfields(self.raw));
    }

    pub fn affected(self: Result) usize {
        const s = std.mem.span(PQcmdTuples(self.raw));
        return std.fmt.parseInt(usize, s, 10) catch 0;
    }

    /// Returns the text value at (row, col), or null for SQL NULL.
    /// The slice is valid until `deinit`.
    pub fn get(self: Result, row: usize, col: usize) ?[]const u8 {
        const r: c_int = @intCast(row);
        const c: c_int = @intCast(col);
        if (PQgetisnull(self.raw, r, c) != 0) return null;
        const len: usize = @intCast(PQgetlength(self.raw, r, c));
        return PQgetvalue(self.raw, r, c)[0..len];
    }
};

/// A fixed-size pool of connections that can be shared across threads.
pub const Pool = struct {
    io: std.Io,
    mutex: std.Io.Mutex = .init,
    available: std.Io.Semaphore,
    free: []Conn,
    free_len: usize,
    conninfo: []const u8,

    pub fn init(allocator: std.mem.Allocator, io: std.Io, conninfo: []const u8, size: usize) !Pool {
        const free = try allocator.alloc(Conn, size);
        errdefer allocator.free(free);
        var n: usize = 0;
        errdefer for (free[0..n]) |c| c.close();
        while (n < size) : (n += 1) free[n] = try Conn.connect(conninfo);
        return .{
            .io = io,
            .available = .{ .permits = size },
            .free = free,
            .free_len = size,
            .conninfo = conninfo,
        };
    }

    pub fn deinit(self: *Pool, allocator: std.mem.Allocator) void {
        for (self.free[0..self.free_len]) |c| c.close();
        allocator.free(self.free);
    }

    /// Blocks until a connection is available. Broken connections are
    /// reset transparently.
    pub fn acquire(self: *Pool) Error!Conn {
        self.available.waitUncancelable(self.io);
        self.mutex.lockUncancelable(self.io);
        self.free_len -= 1;
        const c = self.free[self.free_len];
        self.mutex.unlock(self.io);
        if (!c.isOk() and !c.reset()) {
            self.release(c);
            return error.ConnectFailed;
        }
        return c;
    }

    pub fn release(self: *Pool, c: Conn) void {
        self.mutex.lockUncancelable(self.io);
        self.free[self.free_len] = c;
        self.free_len += 1;
        self.mutex.unlock(self.io);
        self.available.post(self.io);
    }
};
