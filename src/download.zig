//! 설치 파일 받기 — 받으면서 sha256 을 세고, GitHub 가 알려 준 값과 같을 때만 제 이름으로 옮긴다.
const std = @import("std");
const Io = std.Io;
const github = @import("github.zig");
const manifest = @import("manifest.zig");
const Ed25519 = std.crypto.sign.Ed25519;

pub const Progress = struct {
    done: std.atomic.Value(u64) = .init(0),
    total: std.atomic.Value(u64) = .init(0),
};

pub const Integrity = struct {
    digest: [32]u8,
    size: ?u64 = null,
    signature: ?Ed25519.Verifier = null,
};

/// 이미 받은 파일도 새 다운로드와 같은 크기·해시 조건을 적용한다.
pub fn fetchVerified(gpa: std.mem.Allocator, io: Io, url: []const u8, dest: []const u8, check: Integrity, progress: *Progress) !void {
    if (verifyCached(io, dest, check)) return;
    const signed_feed = check.size != null;

    var client: std.http.Client = .{ .allocator = gpa, .io = io };
    defer client.deinit();
    var uri = if (signed_feed) try manifest.httpsUri(url) else try std.Uri.parse(url);
    var redirect_buf: [8 * 1024]u8 = undefined;
    var available: []u8 = &redirect_buf;
    for (0..4) |_| {
        var req = try client.request(.GET, uri, .{
            .headers = .{ .user_agent = .{ .override = github.user_agent }, .accept_encoding = .omit },
            .redirect_behavior = if (signed_feed) .unhandled else .init(3),
            .extra_headers = &.{.{ .name = "accept", .value = "application/octet-stream" }},
            .keep_alive = false,
        });
        defer req.deinit();
        try req.sendBodiless();
        var response = try req.receiveHead(if (signed_feed) &.{} else &redirect_buf);
        if (signed_feed and response.head.status.class() == .redirect) {
            const location = response.head.location orelse return error.BadStatus;
            if (location.len > available.len) return error.InvalidAssetUrl;
            for (location) |c| if (c <= ' ' or c >= 0x7f or c == '\\') return error.InvalidAssetUrl;
            @memcpy(available[0..location.len], location);
            uri = try uri.resolveInPlace(location.len, &available);
            try manifest.checkHttpsUri(uri);
            continue;
        }
        if (response.head.status != .ok) return error.BadStatus;
        return saveVerified(io, &response, dest, check, progress);
    }
    return error.TooManyRedirects;
}

fn verifyCached(io: Io, dest: []const u8, check: Integrity) bool {
    const file = Io.Dir.openFileAbsolute(io, dest, .{}) catch return false;
    defer file.close(io);
    if (check.size) |want| {
        const stat = file.stat(io) catch return false;
        if (stat.size != want) return false;
    }
    var signature = check.signature;
    const sum = hashFile(io, file, &signature) catch return false;
    validate(sum, check.digest, &signature) catch return false;
    return true;
}

fn saveVerified(io: Io, response: *std.http.Client.Response, dest: []const u8, check: Integrity, progress: *Progress) !void {
    const length = response.head.content_length;
    if (check.size) |want| if (length != null and length.? != want) return error.SizeMismatch;
    progress.total.store(check.size orelse length orelse 0, .monotonic);
    progress.done.store(0, .monotonic);

    var part = try Io.Dir.cwd().createFileAtomic(io, dest, .{ .replace = true });
    defer part.deinit(io);
    var file_buf: [64 * 1024]u8 = undefined;
    var fw = part.file.writer(io, &file_buf);
    var hasher = std.crypto.hash.sha2.Sha256.init(.{});
    var signature = check.signature;
    var transfer_buf: [16 * 1024]u8 = undefined;
    const reader = response.reader(&transfer_buf);
    var chunk: [64 * 1024]u8 = undefined;
    var received: u64 = 0;
    while (true) {
        const n = reader.readSliceShort(&chunk) catch return response.bodyErr() orelse error.ReadFailed;
        if (n == 0) break;
        received += n;
        if (check.size) |want| if (received > want) return error.SizeMismatch;
        hasher.update(chunk[0..n]);
        if (signature) |*verifier| verifier.update(chunk[0..n]);
        try fw.interface.writeAll(chunk[0..n]);
        progress.done.store(received, .monotonic);
    }
    if (check.size) |want| if (received != want) return error.SizeMismatch;
    var got: [32]u8 = undefined;
    hasher.final(&got);
    try validate(got, check.digest, &signature);
    try fw.interface.flush();
    try part.replace(io);
}

pub fn fileSha256(io: Io, path: []const u8) ![32]u8 {
    const file = try Io.Dir.openFileAbsolute(io, path, .{});
    defer file.close(io);
    var signature: ?Ed25519.Verifier = null;
    return hashFile(io, file, &signature);
}

fn validate(got: [32]u8, expected: [32]u8, signature: *?Ed25519.Verifier) !void {
    if (!std.mem.eql(u8, &got, &expected)) return error.ChecksumMismatch;
    if (signature.*) |*verifier| verifier.verifyStrict() catch return error.AssetSignatureInvalid;
}

fn hashFile(io: Io, file: Io.File, signature: *?Ed25519.Verifier) ![32]u8 {
    var buf: [64 * 1024]u8 = undefined;
    var fr = file.reader(io, &buf);
    var hasher = std.crypto.hash.sha2.Sha256.init(.{});
    var chunk: [64 * 1024]u8 = undefined;
    while (true) {
        const n = try fr.interface.readSliceShort(&chunk);
        if (n == 0) break;
        hasher.update(chunk[0..n]);
        if (signature.*) |*verifier| verifier.update(chunk[0..n]);
    }
    var out: [32]u8 = undefined;
    hasher.final(&out);
    return out;
}

test "cached asset must match the signed size and SHA-256 and pass the asset signature" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var dir_buf: [1024]u8 = undefined;
    const dir_len = try tmp.dir.realPath(io, &dir_buf);
    const dest = try std.fs.path.join(std.testing.allocator, &.{ dir_buf[0..dir_len], "sample.dmg" });
    defer std.testing.allocator.free(dest);
    const body: [80_000]u8 = @splat(42);
    try tmp.dir.writeFile(io, .{ .sub_path = "sample.dmg", .data = &body });
    const pair = try Ed25519.KeyPair.generateDeterministic(@splat(21));
    const sig = try pair.sign(&body, null);
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(&body, &digest, .{});
    var check = Integrity{ .digest = digest, .size = body.len, .signature = try sig.verifier(pair.public_key) };
    try std.testing.expect(verifyCached(io, dest, check));

    check.size = body.len + 1;
    try std.testing.expect(!verifyCached(io, dest, check));
    check.size = body.len;
    check.signature = try (try pair.sign("different bytes", null)).verifier(pair.public_key);
    try std.testing.expect(!verifyCached(io, dest, check));
}

/// 한 번 다른 주소로 넘긴 뒤 파일을 주는 서버 — GitHub 릴리스와 같은 모양이다.
const TestHost = struct {
    server: Io.net.Server,
    body: []const u8,

    fn serve(host: *TestHost, io: Io) void {
        for (0..2) |_| {
            var stream = host.server.accept(io) catch return;
            defer stream.close(io);
            var in: [4096]u8 = undefined;
            var out: [4096]u8 = undefined;
            var reader = stream.reader(io, &in);
            var writer = stream.writer(io, &out);
            var http = std.http.Server.init(&reader.interface, &writer.interface);
            var request = http.receiveHead() catch return;
            if (std.mem.eql(u8, request.head.target, "/release")) {
                request.respond("", .{ .status = .found, .keep_alive = false, .extra_headers = &.{.{ .name = "location", .value = "/file" }} }) catch return;
            } else {
                request.respond(host.body, .{ .keep_alive = false }) catch return;
            }
        }
    }
};

test "a release asset is downloaded through a redirect and rejected when its bytes differ" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var dir_buf: [1024]u8 = undefined;
    const dir = dir_buf[0..try tmp.dir.realPath(io, &dir_buf)];
    const dest = try std.fs.path.join(gpa, &.{ dir, "sample.dmg" });
    defer gpa.free(dest);
    const body: [200_000]u8 = @splat(7);
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(&body, &digest, .{});

    for ([_]bool{ false, true }) |intact| {
        const address = try Io.net.IpAddress.parse("127.0.0.1", 0);
        var host: TestHost = .{ .server = try address.listen(io, .{ .reuse_address = true }), .body = if (intact) &body else body[1..] };
        defer host.server.deinit(io);
        const thread = try std.Thread.spawn(.{}, TestHost.serve, .{ &host, io });
        const url = try std.fmt.allocPrint(gpa, "http://127.0.0.1:{d}/release", .{host.server.socket.address.getPort()});
        defer gpa.free(url);
        var progress: Progress = .{};
        const result = fetchVerified(gpa, io, url, dest, .{ .digest = digest }, &progress);
        thread.join();
        if (intact) {
            try result;
            try std.testing.expectEqualSlices(u8, &digest, &try fileSha256(io, dest));
            try std.testing.expectEqual(body.len, progress.done.load(.monotonic));
        } else {
            try std.testing.expectError(error.ChecksumMismatch, result);
            try std.testing.expectError(error.FileNotFound, fileSha256(io, dest));
        }
    }
}
