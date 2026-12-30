//! 업데이트 창구 — GitHub 릴리스가 아닌 앱(카사브라우저)의 최신 버전. 누구나 읽는 공개 창구다. 창구 규약은 카사브라우저 레포 `docs/updates.md`:
//! `GET <url>/v1/<platform>/latest.json` → `revision`·`commitTime`·`file`·`size`·`sha256`·`signature`, 버전은 `<url>/v1/files/<file>`.
//! 맥의 `kb` 와 Windows 묶음은 자기 서명이 없다. 발행자 열쇠로 서명한 목록만 받아야 창구가 뚫려도 남의 파일이 깔리지 않는다.
const std = @import("std");
const github = @import("github.zig");
const relay = @import("relay.zig");

const Ecdsa = std.crypto.sign.ecdsa.EcdsaP256Sha256;
const base64 = std.base64.standard;

/// 발행자 공개키의 P-256 점(X, Y). 카사브라우저 레포 `internal/update/signature.go` 와 같은 값이다.
const publisher_key = key: {
    @setEvalBranchQuota(10_000);
    var point: [65]u8 = undefined;
    point[0] = 4;
    base64.Decoder.decode(point[1..], "rn1T39p6vqbs16mhF87jc8+JYaaVi9wK1VjiHQm7+hsD6Sizi7Bdn9IvXq+a+2fPUwBzak9qYspP1OmKbRWV3g==") catch unreachable;
    break :key point;
};

const Manifest = struct {
    revision: []const u8,
    commitTime: []const u8,
    file: []const u8,
    size: u64,
    sha256: []const u8,
    signature: ?[]const u8 = null,
};

pub fn fetchLatest(arena: std.mem.Allocator, client: *std.http.Client, base: []const u8, platform: []const u8) !github.Latest {
    const url = try std.fmt.allocPrint(arena, "{s}/v1/{s}/latest.json", .{ base, platform });
    const reply = try relay.call(arena, client, .{ .url = url });
    switch (reply.status) {
        .ok => {},
        .not_found => return error.NotPublished,
        else => return error.BadStatus,
    }
    return verified(arena, base, platform, reply.body);
}

fn verified(arena: std.mem.Allocator, base: []const u8, platform: []const u8, body: []const u8) !github.Latest {
    const m = std.json.parseFromSliceLeaky(Manifest, arena, body, .{ .ignore_unknown_fields = true }) catch return error.BadManifest;
    try checkSignature(arena, platform, m);
    // 받을 파일 이름은 창구 주소 뒤에 붙는다 — 다른 경로로 새지 않게 맨 이름만 받는다.
    if (m.file.len == 0 or std.mem.indexOfAny(u8, m.file, "/\\?#%") != null or std.mem.startsWith(u8, m.file, ".")) return error.BadManifest;
    if (m.sha256.len != 64) return error.BadManifest;
    return .{
        .version = try commitVersion(arena, m.commitTime),
        .asset = .{
            .name = m.file,
            .size = m.size,
            .digest = try std.fmt.allocPrint(arena, "sha256:{s}", .{m.sha256}),
            .browser_download_url = try std.fmt.allocPrint(arena, "{s}/v1/files/{s}", .{ base, m.file }),
        },
    };
}

/// 서명은 플랫폼과 아래 칸들을 한 줄씩 묶는다. 파일은 SHA-256 으로 묶인다.
fn checkSignature(arena: std.mem.Allocator, platform: []const u8, m: Manifest) !void {
    const encoded = m.signature orelse return error.ManifestSignatureInvalid;
    var raw: [Ecdsa.Signature.encoded_length]u8 = undefined;
    const len = base64.Decoder.calcSizeForSlice(encoded) catch return error.ManifestSignatureInvalid;
    if (len != raw.len) return error.ManifestSignatureInvalid;
    base64.Decoder.decode(&raw, encoded) catch return error.ManifestSignatureInvalid;
    const signed = try std.fmt.allocPrint(arena, "kasa-browser-update\n{s}\n{s}\n{d}\n{s}\n{d}\n{s}\n", .{
        platform, m.revision, try unixSeconds(m.commitTime), m.file, m.size, m.sha256,
    });
    const key = Ecdsa.PublicKey.fromSec1(&publisher_key) catch return error.ManifestSignatureInvalid;
    Ecdsa.Signature.fromBytes(raw).verify(signed, key) catch return error.ManifestSignatureInvalid;
}

/// 매일 쓰는 버전의 버전 번호 — 커밋 시각을 UTC 로 맞춰 `2026.11.27.0143`. 점으로 나눈 숫자라 `catalog.compareVersions` 로 비교된다.
/// 창구는 `+09:00` 처럼 시간대를 붙이고 Go 빌드 기록(`vcs.time`)은 `Z` 라 같은 커밋이 같은 번호가 되게 UTC 로 바꾼다.
pub fn commitVersion(arena: std.mem.Allocator, stamp: []const u8) ![]const u8 {
    const minutes = @divFloor(try unixSeconds(stamp), 60);
    const days = @divFloor(minutes, 1440);
    const in_day = @mod(minutes, 1440);
    const ymd = civilFromDays(days);
    if (ymd[0] < 1) return error.BadTime;
    const u = struct {
        fn of(x: i64) u64 {
            return @intCast(x);
        }
    }.of;
    return std.fmt.allocPrint(arena, "{d}.{d:0>2}.{d:0>2}.{d:0>2}{d:0>2}", .{ u(ymd[0]), u(ymd[1]), u(ymd[2]), u(@divFloor(in_day, 60)), u(@mod(in_day, 60)) });
}

fn unixSeconds(stamp: []const u8) !i64 {
    if (stamp.len < 19 or stamp[4] != '-' or stamp[7] != '-' or stamp[10] != 'T') return error.BadTime;
    const year = try std.fmt.parseInt(i64, stamp[0..4], 10);
    const month = try std.fmt.parseInt(i64, stamp[5..7], 10);
    const day = try std.fmt.parseInt(i64, stamp[8..10], 10);
    const hour = try std.fmt.parseInt(i64, stamp[11..13], 10);
    const minute = try std.fmt.parseInt(i64, stamp[14..16], 10);
    const second = try std.fmt.parseInt(i64, stamp[17..19], 10);
    var rest = stamp[19..];
    if (rest.len > 0 and rest[0] == '.') {
        var i: usize = 1;
        while (i < rest.len and std.ascii.isDigit(rest[i])) i += 1;
        rest = rest[i..];
    }
    var offset: i64 = 0;
    if (rest.len == 6 and (rest[0] == '+' or rest[0] == '-')) {
        const oh = try std.fmt.parseInt(i64, rest[1..3], 10);
        const om = try std.fmt.parseInt(i64, rest[4..6], 10);
        offset = (oh * 60 + om) * (if (rest[0] == '-') @as(i64, -1) else 1);
    } else if (!(rest.len == 1 and rest[0] == 'Z')) return error.BadTime;
    return (daysFromCivil(year, month, day) * 1440 + hour * 60 + minute - offset) * 60 + second;
}

/// 1970-01-01 부터의 날 수(Howard Hinnant 의 civil 계산).
fn daysFromCivil(y_in: i64, m: i64, d: i64) i64 {
    const y = if (m <= 2) y_in - 1 else y_in;
    const era = @divFloor(y, 400);
    const yoe = y - era * 400;
    const mp = @mod(m + 9, 12);
    const doy = @divFloor(153 * mp + 2, 5) + d - 1;
    const doe = yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy;
    return era * 146097 + doe - 719468;
}

fn civilFromDays(z_in: i64) [3]i64 {
    const z = z_in + 719468;
    const era = @divFloor(z, 146097);
    const doe = z - era * 146097;
    const yoe = @divFloor(doe - @divFloor(doe, 1460) + @divFloor(doe, 36524) - @divFloor(doe, 146096), 365);
    const doy = doe - (365 * yoe + @divFloor(yoe, 4) - @divFloor(yoe, 100));
    const mp = @divFloor(5 * doy + 2, 153);
    const d = doy - @divFloor(153 * mp + 2, 5) + 1;
    const m = if (mp < 10) mp + 3 else mp - 9;
    return .{ yoe + era * 400 + (if (m <= 2) @as(i64, 1) else 0), m, d };
}

test "commit time becomes the same UTC version from either source" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqualStrings("2026.11.27.0143", try commitVersion(a, "2026-11-27T10:43:28+09:00"));
    try std.testing.expectEqualStrings("2026.11.27.0143", try commitVersion(a, "2026-11-27T01:43:28Z"));
    try std.testing.expectEqualStrings("2026.12.31.2330", try commitVersion(a, "2027-01-01T08:30:00+09:00"));
    try std.testing.expectEqualStrings("2024.02.29.2359", try commitVersion(a, "2024-02-29T23:59:59.123Z"));
    try std.testing.expectError(error.BadTime, commitVersion(a, "yesterday"));
}

test "only the publisher's manifest for this platform is taken" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // 창구가 실제로 준 목록 둘.
    const mac =
        \\{"revision":"6652a1e6d82b1ee8ee5b809915650e8a9f86aae8","commitTime":"2026-12-31T01:32:46+09:00","published":"2026-12-30T16:55:30.095508Z","file":"darwin-arm64-6652a1e6d82b.zip","size":237359213,"sha256":"633821229c8251d3b9f8222523bb348e802db7045801433bd6c834b9a4d697fd","signature":"X7F56zSs2i9IHTS3z6tV430OoiEa2AwQmpJN0C13r1Eb8UIiKcrGkxAQBX7ueiyPPcfGpdKUfWrjRW9AcB/JzQ=="}
    ;
    const windows =
        \\{"revision":"6652a1e6d82b1ee8ee5b809915650e8a9f86aae8","commitTime":"2026-12-31T01:32:46+09:00","published":"2026-12-30T16:56:14.293475Z","file":"windows-amd64-6652a1e6d82b.zip","size":211423748,"sha256":"244d0c9f999c6b60c7a14558d11f3b1d9d76f2c320decc8378a4bc9eb8aa8ded","signature":"9l5dGSAmDPhhaXtIv6ycPasdPuz3hLcDPn76579o8KxWDLq78v7/vqln//iviZlZUJsTo7thWwb6ROLIdf+hIQ=="}
    ;
    const base = "https://update.test";
    const latest = try verified(a, base, "darwin-arm64", mac);
    try std.testing.expectEqualStrings("https://update.test/v1/files/darwin-arm64-6652a1e6d82b.zip", latest.asset.browser_download_url);
    try std.testing.expectEqualStrings("2026.12.30.1632", latest.version);
    _ = try verified(a, base, "windows-amd64", windows);

    try std.testing.expectError(error.ManifestSignatureInvalid, verified(a, base, "windows-amd64", mac));
    for ([_][2][]const u8{
        .{ "\"signature\"", "\"was\"" },
        .{ "\"signature\":\"", "\"signature\":\"AAAA" },
        .{ "\"revision\":\"6", "\"revision\":\"7" },
        .{ "01:32:46", "01:32:47" },
        .{ "darwin-arm64-6652a1e6d82b.zip", "darwin-arm64-7652a1e6d82b.zip" },
        .{ "\"size\":2", "\"size\":3" },
        .{ "\"sha256\":\"", "\"sha256\":\"0" },
    }) |change| {
        const changed = try std.mem.replaceOwned(u8, a, mac, change[0], change[1]);
        try std.testing.expect(!std.mem.eql(u8, changed, mac));
        try std.testing.expectError(error.ManifestSignatureInvalid, verified(a, base, "darwin-arm64", changed));
    }
}
