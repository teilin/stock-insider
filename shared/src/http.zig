//! Polite HTTP GET client shared by the market jobs: enforces a minimum
//! interval between requests and retries transient failures with backoff.
const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;

pub const Client = struct {
    http: std.http.Client,
    io: Io,
    user_agent: []const u8,
    min_interval_ms: i64,
    last_request: ?Io.Timestamp = null,

    pub fn init(gpa: Allocator, io: Io, user_agent: []const u8, min_interval_ms: i64) Client {
        return .{
            .http = .{ .allocator = gpa, .io = io },
            .io = io,
            .user_agent = user_agent,
            .min_interval_ms = min_interval_ms,
        };
    }

    pub fn deinit(self: *Client) void {
        self.http.deinit();
    }

    pub const GetError = error{ NotFound, HttpError, OutOfMemory };

    /// GETs `url` and returns the body (owned by `allocator`).
    /// 404 and 403 map to `error.NotFound`. Retries on 429/5xx and network
    /// errors with exponential backoff (1s, 2s, 4s, 8s, 16s).
    pub fn get(self: *Client, allocator: Allocator, url: []const u8) GetError![]u8 {
        var attempt: u6 = 0;
        while (true) : (attempt += 1) {
            self.throttle();
            var body: Io.Writer.Allocating = .init(allocator);
            errdefer body.deinit();

            const result = self.http.fetch(.{
                .location = .{ .url = url },
                .response_writer = &body.writer,
                .headers = .{ .user_agent = .{ .override = self.user_agent } },
            });

            const retryable = if (result) |r| switch (r.status) {
                .ok => return body.toOwnedSlice(),
                .not_found, .forbidden => {
                    if (r.status == .forbidden) std.log.warn("403 for {s} (check the User-Agent)", .{url});
                    body.deinit();
                    return error.NotFound;
                },
                .too_many_requests, .internal_server_error, .bad_gateway, .service_unavailable, .gateway_timeout => true,
                else => blk: {
                    std.log.err("GET {s}: HTTP {d}", .{ url, @intFromEnum(r.status) });
                    break :blk false;
                },
            } else |err| blk: {
                std.log.warn("GET {s}: {t}", .{ url, err });
                break :blk true;
            };
            body.deinit();

            if (!retryable or attempt >= 5) return error.HttpError;
            const backoff_ms: i64 = @as(i64, 1000) << attempt;
            std.log.info("retrying {s} in {d}ms", .{ url, backoff_ms });
            self.io.sleep(.fromMilliseconds(backoff_ms), .awake) catch {};
        }
    }

    fn throttle(self: *Client) void {
        const now = Io.Timestamp.now(self.io, .awake);
        if (self.last_request) |last| {
            const elapsed = last.durationTo(now).toMilliseconds();
            if (elapsed < self.min_interval_ms) {
                self.io.sleep(.fromMilliseconds(self.min_interval_ms - elapsed), .awake) catch {};
            }
        }
        self.last_request = Io.Timestamp.now(self.io, .awake);
    }
};
