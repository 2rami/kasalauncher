//! 설치 파일 받기 — 받으면서 sha256 을 세고, GitHub 가 알려 준 값과 같을 때만 제 이름으로 옮긴다.
const std = @import("std");
const Io = std.Io;
const github = @import("github.zig");

pub const Progress = struct {
    done: std.atomic.Value(u64) = .init(0),
    total: std.atomic.Value(u64) = .init(0),
};

/// `dest` 가 이미 있고 해시가 맞으면 다시 받지 않는다. `bearer` 는 창구 앱의 토큰 — 그 창구 주소로만 간다.
pub fn fetchVerified(gpa: std.mem.Allocator, io: Io, url: []const u8, bearer: ?[]const u8, dest: []const u8, expected: [32]u8, progress: *Progress) !void {
    if (fileSha256(io, dest)) |sum| {
        if (std.mem.eql(u8, &sum, &expected)) return;
    } else |_| {}

    const part = try std.fmt.allocPrint(gpa, "{s}.part", .{dest});
    defer gpa.free(part);
    errdefer Io.Dir.deleteFileAbsolute(io, part) catch {};

    var client: std.http.Client = .{ .allocator = gpa, .io = io };
    defer client.deinit();

    var auth_buf: [256]u8 = undefined;
    // Zig 0.17 의 `privileged_headers` 는 요청에 실리지 않는다 — 토큰은 표준 authorization 머리로 싣고, 대신 넘겨주기를 막는다.
    const authorization: std.http.Client.Request.Headers.Value = if (bearer) |t| .{ .override = try std.fmt.bufPrint(&auth_buf, "Bearer {s}", .{t}) } else .default;
    var req = try client.request(.GET, try std.Uri.parse(url), .{
        .headers = .{ .user_agent = .{ .override = github.user_agent }, .accept_encoding = .omit, .authorization = authorization },
        .redirect_behavior = if (bearer != null) .not_allowed else .init(3),
        .extra_headers = &.{.{ .name = "accept", .value = "application/octet-stream" }},
    });
    defer req.deinit();
    try req.sendBodiless();
    var redirect_buf: [8 * 1024]u8 = undefined;
    var response = try req.receiveHead(&redirect_buf);
    if (response.head.status != .ok) return error.BadStatus;
    progress.total.store(response.head.content_length orelse 0, .monotonic);
    progress.done.store(0, .monotonic);

    const file = try Io.Dir.createFileAbsolute(io, part, .{ .truncate = true });
    var file_buf: [64 * 1024]u8 = undefined;
    var fw = file.writer(io, &file_buf);
    var hasher = std.crypto.hash.sha2.Sha256.init(.{});
    {
        defer file.close(io);
        var transfer_buf: [16 * 1024]u8 = undefined;
        const reader = response.reader(&transfer_buf);
        var chunk: [64 * 1024]u8 = undefined;
        while (true) {
            const n = reader.readSliceShort(&chunk) catch return response.bodyErr() orelse error.ReadFailed;
            if (n == 0) break;
            hasher.update(chunk[0..n]);
            try fw.interface.writeAll(chunk[0..n]);
            _ = progress.done.fetchAdd(n, .monotonic);
        }
        try fw.interface.flush();
    }
    var got: [32]u8 = undefined;
    hasher.final(&got);
    if (!std.mem.eql(u8, &got, &expected)) return error.ChecksumMismatch;
    try Io.Dir.renameAbsolute(part, dest, io);
}

pub fn fileSha256(io: Io, path: []const u8) ![32]u8 {
    const file = try Io.Dir.openFileAbsolute(io, path, .{});
    defer file.close(io);
    var buf: [64 * 1024]u8 = undefined;
    var fr = file.reader(io, &buf);
    var hasher = std.crypto.hash.sha2.Sha256.init(.{});
    var chunk: [64 * 1024]u8 = undefined;
    while (true) {
        const n = try fr.interface.readSliceShort(&chunk);
        if (n == 0) break;
        hasher.update(chunk[0..n]);
    }
    var out: [32]u8 = undefined;
    hasher.final(&out);
    return out;
}
