//! 업데이트 창구 — 공개 GitHub 릴리스가 아닌 앱(카사브라우저)의 최신 판. 주소와 토큰은 KASA 관문이 허락한 계정의 런처에게만
//! 준다(`/relay/launcher/channels`). 창구 규약은 카사브라우저 레포 `docs/updates.md`:
//! `GET <url>/v1/<platform>/latest.json` → `revision`·`commitTime`·`file`·`size`·`sha256`, 판은 `<url>/v1/files/<file>`.
const std = @import("std");
const github = @import("github.zig");
const relay = @import("relay.zig");

pub const Creds = struct {
    url: []const u8,
    token: []const u8,
};

const Manifest = struct {
    revision: []const u8,
    commitTime: []const u8,
    file: []const u8,
    size: u64,
    sha256: []const u8,
};

pub fn fetchLatest(arena: std.mem.Allocator, client: *std.http.Client, creds: Creds, platform: []const u8) !github.Latest {
    const url = try std.fmt.allocPrint(arena, "{s}/v1/{s}/latest.json", .{ creds.url, platform });
    const reply = try relay.call(arena, client, .{ .url = url, .token = creds.token });
    switch (reply.status) {
        .ok => {},
        .unauthorized => return error.ChannelDenied,
        .not_found => return error.NotPublished,
        else => return error.BadStatus,
    }
    const m = try std.json.parseFromSliceLeaky(Manifest, arena, reply.body, .{ .ignore_unknown_fields = true });
    // 받을 파일 이름은 창구 주소 뒤에 붙는다 — 다른 경로로 새지 않게 맨 이름만 받는다.
    if (m.file.len == 0 or std.mem.indexOfAny(u8, m.file, "/\\?#%") != null or std.mem.startsWith(u8, m.file, ".")) return error.BadManifest;
    if (m.sha256.len != 64) return error.BadManifest;
    return .{
        .version = try commitVersion(arena, m.commitTime),
        .asset = .{
            .name = m.file,
            .size = m.size,
            .digest = try std.fmt.allocPrint(arena, "sha256:{s}", .{m.sha256}),
            .browser_download_url = try std.fmt.allocPrint(arena, "{s}/v1/files/{s}", .{ creds.url, m.file }),
        },
    };
}

/// 매일 판의 판 번호 — 커밋 시각을 UTC 로 맞춰 `2026.11.27.0143`. 점으로 나눈 숫자라 `catalog.compareVersions` 로 비교된다.
/// 창구는 `+09:00` 처럼 시간대를 붙이고 Go 빌드 기록(`vcs.time`)은 `Z` 라 같은 커밋이 같은 번호가 되게 UTC 로 바꾼다.
pub fn commitVersion(arena: std.mem.Allocator, stamp: []const u8) ![]const u8 {
    if (stamp.len < 19 or stamp[4] != '-' or stamp[7] != '-' or stamp[10] != 'T') return error.BadTime;
    const year = try std.fmt.parseInt(i64, stamp[0..4], 10);
    const month = try std.fmt.parseInt(i64, stamp[5..7], 10);
    const day = try std.fmt.parseInt(i64, stamp[8..10], 10);
    const hour = try std.fmt.parseInt(i64, stamp[11..13], 10);
    const minute = try std.fmt.parseInt(i64, stamp[14..16], 10);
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
    const minutes = daysFromCivil(year, month, day) * 1440 + hour * 60 + minute - offset;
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
