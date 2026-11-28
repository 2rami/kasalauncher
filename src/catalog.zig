//! 카탈로그 — 런처가 아는 앱과 각 OS의 설치 파일을 찾는 규칙. 앱의 최신 판은 각 앱의 GitHub 릴리스에서 온다.
const std = @import("std");

pub const default_json = @embedFile("catalog.json");

pub const MacOS = struct {
    /// 릴리스 자산 이름 패턴. `*` 하나 이상이 아무 글자와 맞는다.
    asset: []const u8,
    /// 설치될 `.app` 이름. 지우기·바꿔 넣기의 대상이라 `checkBundleName` 을 통과해야 한다.
    bundle: []const u8,
    /// 있으면 받은 앱의 서명 팀이 이것이어야 설치한다.
    team: ?[]const u8 = null,
};

pub const Windows = struct {
    asset: []const u8,
    /// 설치 목록(Uninstall 키)의 DisplayName. 설치된 판을 읽는 데 쓴다.
    display_name: []const u8,
    /// 설치 폴더 안의 실행 파일(`bin\\app.exe` 처럼 폴더 안쪽 경로도 된다). 돌고 있나 볼 때는 파일 이름만 쓴다.
    exe: []const u8,
};

pub const App = struct {
    id: []const u8,
    name: []const u8,
    tagline: []const u8 = "",
    repo: []const u8,
    tag_prefix: []const u8 = "v",
    prerelease: bool = false,
    macos: ?MacOS = null,
    windows: ?Windows = null,
};

pub const Catalog = struct {
    schema: []const u8,
    apps: []App,
};

pub const schema = "kasalauncher-catalog/1";

pub fn parse(arena: std.mem.Allocator, json: []const u8) !Catalog {
    const cat = try std.json.parseFromSliceLeaky(Catalog, arena, json, .{ .ignore_unknown_fields = true });
    if (!std.mem.eql(u8, cat.schema, schema)) return error.UnknownCatalogSchema;
    for (cat.apps) |app| {
        if (!validId(app.id)) return error.InvalidAppId;
        if (!validRepo(app.repo)) return error.InvalidRepo;
        if (app.macos) |m| try checkBundleName(m.bundle);
        if (app.windows) |w| if (w.exe.len == 0 or w.exe[0] == '\\' or std.mem.indexOfAny(u8, w.exe, "/:") != null or
            std.mem.indexOf(u8, w.exe, "..") != null or !std.mem.endsWith(u8, w.exe, ".exe")) return error.InvalidExe;
    }
    return cat;
}

fn validId(id: []const u8) bool {
    if (id.len == 0 or id.len > 40) return false;
    for (id) |c| if (!(std.ascii.isLower(c) or std.ascii.isDigit(c) or c == '-')) return false;
    return true;
}

fn validRepo(repo: []const u8) bool {
    const slash = std.mem.indexOfScalar(u8, repo, '/') orelse return false;
    if (slash == 0 or slash == repo.len - 1 or std.mem.indexOfScalarPos(u8, repo, slash + 1, '/') != null) return false;
    for (repo) |c| if (!(std.ascii.isAlphanumeric(c) or c == '-' or c == '_' or c == '.' or c == '/')) return false;
    return std.mem.indexOf(u8, repo, "..") == null;
}

/// 번들 이름은 설치 폴더 바로 아래의 `.app` 하나여야 한다 — 바꿔 넣기·옛 판 지우기가 이 이름으로 경로를 짓는다.
pub fn checkBundleName(name: []const u8) !void {
    if (name.len < 5 or name.len > 80 or !std.mem.endsWith(u8, name, ".app")) return error.InvalidBundleName;
    if (name[0] == '.' or std.mem.indexOfAny(u8, name, "/\\:\x00") != null) return error.InvalidBundleName;
}

/// `*` 가 들어간 패턴 맞추기. 다른 특수 글자는 없다.
pub fn globMatch(pattern: []const u8, text: []const u8) bool {
    var p: usize = 0;
    var t: usize = 0;
    var star: ?usize = null;
    var mark: usize = 0;
    while (t < text.len) {
        if (p < pattern.len and pattern[p] == '*') {
            star = p;
            p += 1;
            mark = t;
        } else if (p < pattern.len and pattern[p] == text[t]) {
            p += 1;
            t += 1;
        } else if (star) |s| {
            p = s + 1;
            mark += 1;
            t = mark;
        } else return false;
    }
    while (p < pattern.len and pattern[p] == '*') p += 1;
    return p == pattern.len;
}

/// 점으로 나눈 숫자 판의 크기 비교. 숫자가 아닌 꼬리(`-beta` 등)는 무시한다.
pub fn compareVersions(a: []const u8, b: []const u8) std.math.Order {
    var ia = std.mem.splitScalar(u8, a, '.');
    var ib = std.mem.splitScalar(u8, b, '.');
    while (true) {
        const pa = ia.next();
        const pb = ib.next();
        if (pa == null and pb == null) return .eq;
        const na = leadingNumber(pa orelse "0");
        const nb = leadingNumber(pb orelse "0");
        if (na != nb) return std.math.order(na, nb);
    }
}

fn leadingNumber(part: []const u8) u64 {
    var n: u64 = 0;
    for (part) |c| {
        if (!std.ascii.isDigit(c)) break;
        n = n *| 10 +| (c - '0');
    }
    return n;
}

test "기본 카탈로그를 읽는다" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const cat = try parse(arena.allocator(), default_json);
    try std.testing.expect(cat.apps.len >= 3);
    try std.testing.expectEqualStrings("kasaterm", cat.apps[0].id);
}

test "자산 패턴" {
    try std.testing.expect(globMatch("kasaterm-v*.dmg", "kasaterm-v0.2.286.dmg"));
    try std.testing.expect(!globMatch("kasaterm-v*.dmg", "kasaterm-v0.2.286.dmg.sha256"));
    try std.testing.expect(globMatch("KasaLite-*-macos-arm64.dmg", "KasaLite-0.3.2-macos-arm64.dmg"));
    try std.testing.expect(!globMatch("kasaterm-v*-windows-x86_64.msi", "kasaterm-v0.2.286-windows-x86_64-portable.zip"));
}

test "판 비교" {
    try std.testing.expectEqual(std.math.Order.lt, compareVersions("0.2.280", "0.2.286"));
    try std.testing.expectEqual(std.math.Order.gt, compareVersions("0.10.0", "0.9.9"));
    try std.testing.expectEqual(std.math.Order.eq, compareVersions("1.0", "1.0.0"));
}

test "번들 이름은 폴더 밖을 못 가리킨다" {
    try checkBundleName("KasaDesk.app");
    try std.testing.expectError(error.InvalidBundleName, checkBundleName("../x.app"));
    try std.testing.expectError(error.InvalidBundleName, checkBundleName(".app"));
    try std.testing.expectError(error.InvalidBundleName, checkBundleName("Kasa"));
}
