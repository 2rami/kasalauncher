//! 카사 관문(`/relay/*`)에 묻는 HTTP. 요청마다 마감을 둔다 — 길게 기다리는 동기화가 끊긴 연결에서
//! 영영 안 돌아오면 다른 기기 업데이트도 영영 안 받는다.
const std = @import("std");
const Io = std.Io;

pub const user_agent = "kasalauncher";

pub const Reply = struct {
    status: std.http.Status,
    body: []u8,
};

pub const Request = struct {
    method: std.http.Method = .GET,
    url: []const u8,
    token: ?[]const u8 = null,
    json: ?[]const u8 = null,
    /// 이 안에 답이 없으면 `error.Timeout`.
    within_ms: i64 = 15_000,
    max_body: ?usize = null,
    redirects: ?std.http.Client.Request.RedirectBehavior = null,
};

pub fn call(arena: std.mem.Allocator, client: *std.http.Client, r: Request) !Reply {
    const U = union(enum) {
        done: anyerror!Reply,
        late: Io.Cancelable!void,
    };
    const io = client.io;
    var slots: [2]U = undefined;
    var sel: Io.Select(U) = .init(io, &slots);
    try sel.concurrent(.done, send, .{ arena, client, r });
    sel.concurrent(.late, Io.sleep, .{ io, Io.Duration.fromMilliseconds(r.within_ms), .awake }) catch |err| {
        sel.cancelDiscard();
        return err;
    };
    const first = sel.await() catch |err| {
        sel.cancelDiscard();
        return err;
    };
    sel.cancelDiscard();
    return switch (first) {
        .done => |reply| reply,
        .late => error.Timeout,
    };
}

fn send(arena: std.mem.Allocator, client: *std.http.Client, r: Request) anyerror!Reply {
    var auth_buf: [256]u8 = undefined;
    var headers: [1]std.http.Header = undefined;
    var n: usize = 0;
    if (r.token) |t| {
        headers[0] = .{ .name = "authorization", .value = try std.fmt.bufPrint(&auth_buf, "Bearer {s}", .{t}) };
        n = 1;
    }
    var out: Io.Writer.Allocating = .init(arena);
    var capped: Io.Writer = if (r.max_body) |max| .fixed(try arena.alloc(u8, max)) else undefined;
    const res = try client.fetch(.{
        .location = .{ .url = r.url },
        .method = r.method,
        .payload = r.json,
        // 연결을 다시 쓰지 않는다 — 마감으로 끊은 요청의 연결이 다음 요청에 섞이지 않게.
        .keep_alive = false,
        .headers = .{
            .user_agent = .{ .override = user_agent },
            .accept_encoding = .omit,
            .content_type = if (r.json != null) .{ .override = "application/json" } else .default,
        },
        .extra_headers = headers[0..n],
        .response_writer = if (r.max_body != null) &capped else &out.writer,
        .redirect_behavior = r.redirects,
    });
    return .{ .status = res.status, .body = if (r.max_body != null) capped.buffered() else out.written() };
}
