//! 앱의 최신 버전 — GitHub 릴리스 목록에서 이 OS의 설치 파일이 있는 가장 새 릴리스를 고른다.
const std = @import("std");
const Io = std.Io;
const catalog = @import("catalog.zig");

pub const user_agent = "kasalauncher";

pub const Asset = struct {
    name: []const u8,
    size: u64,
    /// `sha256:<64 hex>` — GitHub 가 자산마다 계산해 준다.
    digest: ?[]const u8 = null,
    browser_download_url: []const u8,
};

pub const Release = struct {
    tag_name: []const u8,
    draft: bool = false,
    prerelease: bool = false,
    assets: []Asset = &.{},
};

pub const Latest = struct {
    version: []const u8,
    asset: Asset,
};

pub const Fetched = struct {
    releases: []Release,
    /// 한도에 걸려 지난번 받아 둔 목록을 썼다.
    stale: bool = false,
};

/// 릴리스 목록을 받는다. 지난번 응답과 ETag 를 `cache_dir/releases/` 에 두고 조건부로 묻는다 — 바뀌지 않았으면(304)
/// 몸통을 다시 받지 않는다. 무인증 요청은 304 도 시간당 한도(60회, 같은 집의 기기들이 나눠 쓴다)를 쓰므로 확인은 띄엄띄엄
/// 하고, 한도에 걸리면 받아 둔 목록을 쓴다.
/// `client` 는 한 번의 확인 동안 앱들이 같이 쓴다 — 만들 때마다 시스템 인증서를 다시 읽는다(Windows 에서 느리다).
pub fn fetchReleases(arena: std.mem.Allocator, client: *std.http.Client, repo: []const u8, cache_dir: []const u8) !Fetched {
    const io = client.io;
    const dir = try std.fmt.allocPrint(arena, "{s}/releases", .{cache_dir});
    Io.Dir.cwd().createDirPath(io, dir) catch {};
    const key = try std.mem.replaceOwned(u8, arena, repo, "/", "__");
    const body_path = try std.fmt.allocPrint(arena, "{s}/{s}.json", .{ dir, key });
    const etag_path = try std.fmt.allocPrint(arena, "{s}/{s}.etag", .{ dir, key });
    const cached = Io.Dir.cwd().readFileAlloc(io, body_path, arena, .limited(8 * 1024 * 1024)) catch null;
    const etag = if (cached != null) Io.Dir.cwd().readFileAlloc(io, etag_path, arena, .limited(256)) catch null else null;

    const url = try std.fmt.allocPrint(arena, "https://api.github.com/repos/{s}/releases?per_page=15", .{repo});
    var headers: [3]std.http.Header = .{
        .{ .name = "accept", .value = "application/vnd.github+json" },
        .{ .name = "x-github-api-version", .value = "2022-11-28" },
        .{ .name = "if-none-match", .value = "" },
    };
    const extra: []const std.http.Header = if (etag) |t| blk: {
        headers[2].value = std.mem.trim(u8, t, " \r\n");
        break :blk &headers;
    } else headers[0..2];

    // 연결을 다시 쓰지 않는다 — 304·한도 응답의 몸통을 안 읽고 돌아가면 다음 요청이 그 연결에서 끝없이 기다렸다.
    var req = try client.request(.GET, try std.Uri.parse(url), .{
        .headers = .{ .user_agent = .{ .override = user_agent }, .accept_encoding = .omit },
        .extra_headers = extra,
        .keep_alive = false,
    });
    defer req.deinit();
    try req.sendBodiless();
    var redirect_buf: [8 * 1024]u8 = undefined;
    var response = try req.receiveHead(&redirect_buf);

    switch (response.head.status) {
        .ok => {},
        .not_modified => if (cached) |c| return .{ .releases = try parseReleases(arena, c) } else return error.BadStatus,
        .forbidden, .too_many_requests => if (cached) |c|
            return .{ .releases = try parseReleases(arena, c), .stale = true }
        else
            return error.RateLimited,
        .not_found => return error.RepoNotFound,
        else => return error.BadStatus,
    }
    var new_etag: ?[]const u8 = null;
    var it = response.head.iterateHeaders();
    while (it.next()) |h| if (std.ascii.eqlIgnoreCase(h.name, "etag")) {
        new_etag = try arena.dupe(u8, h.value);
    };
    var body: Io.Writer.Allocating = .init(arena);
    var transfer_buf: [16 * 1024]u8 = undefined;
    _ = response.reader(&transfer_buf).streamRemaining(&body.writer) catch return response.bodyErr() orelse error.ReadFailed;
    const releases = try parseReleases(arena, body.written());
    Io.Dir.cwd().writeFile(io, .{ .sub_path = body_path, .data = body.written() }) catch {};
    if (new_etag) |t| Io.Dir.cwd().writeFile(io, .{ .sub_path = etag_path, .data = t }) catch {};
    return .{ .releases = releases };
}

fn parseReleases(arena: std.mem.Allocator, json: []const u8) ![]Release {
    return std.json.parseFromSliceLeaky([]Release, arena, json, .{ .ignore_unknown_fields = true });
}

/// 목록은 새것부터 온다. 두 채널은 GitHub의 prerelease 플래그로 구분한다.
pub fn pickLatest(releases: []const Release, app: catalog.App, asset_pattern: []const u8, selected: catalog.ReleaseChannel) ?Latest {
    for (releases) |rel| {
        if (rel.draft or rel.prerelease != (selected == .preview)) continue;
        if (!std.mem.startsWith(u8, rel.tag_name, app.tag_prefix)) continue;
        for (rel.assets) |asset| {
            if (!catalog.globMatch(asset_pattern, asset.name)) continue;
            return .{ .version = rel.tag_name[app.tag_prefix.len..], .asset = asset };
        }
    }
    return null;
}

/// `sha256:` 꼬리의 64자 hex 를 바이트로. 모양이 다르면 null.
pub fn digestBytes(digest: ?[]const u8) ?[32]u8 {
    const d = digest orelse return null;
    if (!std.mem.startsWith(u8, d, "sha256:") or d.len != 7 + 64) return null;
    var out: [32]u8 = undefined;
    _ = std.fmt.hexToBytes(&out, d[7..]) catch return null;
    return out;
}

test "선택한 채널에 해당하는 GitHub 릴리스만 읽는다" {
    const assets = [_]Asset{
        .{ .name = "kasaterm-v0.2.286-windows-x86_64.msi", .size = 1, .browser_download_url = "u" },
        .{ .name = "kasaterm-v0.2.286.dmg", .size = 2, .browser_download_url = "u2" },
    };
    const releases = [_]Release{
        .{ .tag_name = "v0.2.286", .prerelease = true, .assets = @constCast(&assets) },
        .{ .tag_name = "v0.2.1", .assets = @constCast(&assets) },
    };
    const app: catalog.App = .{ .id = "kasaterm", .name = "k", .repo = "2rami/kasaterm" };
    const got = pickLatest(&releases, app, "kasaterm-v*.dmg", .preview).?;
    try std.testing.expectEqualStrings("0.2.286", got.version);
    try std.testing.expectEqual(@as(u64, 2), got.asset.size);
    try std.testing.expectEqualStrings("0.2.1", pickLatest(&releases, app, "kasaterm-v*.dmg", .stable).?.version);
    try std.testing.expect(pickLatest(releases[1..], app, "kasaterm-v*.dmg", .preview) == null);
}

test "해시 모양" {
    try std.testing.expect(digestBytes("sha256:15e8cdfd0254057d20e87ee46604db4177a90a6cd771c9c8db15a47ba7daf6c4") != null);
    try std.testing.expect(digestBytes("md5:abc") == null);
    try std.testing.expect(digestBytes(null) == null);
}
