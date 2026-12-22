//! 카탈로그 — 런처가 아는 앱과 각 OS의 설치 파일을 찾는 규칙. 앱의 최신 버전은 각 앱의 GitHub 릴리스에서, `channel` 이 있는 앱은
//! 그 공개 업데이트 창구(`channel.zig`)에서 온다.
const std = @import("std");

pub const default_json = @embedFile("catalog.json");

/// `dmg`·`msi` 는 설치 파일, `zip` 은 앱을 통째로 묶은 것(창구 앱).
pub const Package = enum { dmg, msi, zip };
pub const ReleaseChannel = enum {
    stable,
    preview,

    pub fn jsonParse(arena: std.mem.Allocator, source: anytype, options: std.json.ParseOptions) !ReleaseChannel {
        const token = try source.nextAllocMax(arena, .alloc_if_needed, options.max_value_len.?);
        const name = switch (token) {
            .string, .allocated_string => |s| s,
            else => return error.UnexpectedToken,
        };
        return std.meta.stringToEnum(ReleaseChannel, name) orelse error.InvalidEnumTag;
    }
};

pub const MacOS = struct {
    /// 릴리스 자산 이름 패턴. `*` 하나 이상이 아무 글자와 맞는다. 창구 앱은 창구의 플랫폼 이름(`darwin-arm64`). 로컬 앱은 없다.
    asset: []const u8 = "",
    /// 설치될 `.app` 이름. 지우기·바꿔 넣기의 대상이라 `checkBundleName` 을 통과해야 한다.
    bundle: []const u8,
    /// 있으면 응용 프로그램 폴더에 없을 때 LaunchServices 가 아는 이 번들 id 의 앱을 쓴다 — 지은 자리에서 그대로 쓰는 앱.
    bundle_id: ?[]const u8 = null,
    /// 있으면 받은 앱의 서명 팀이 이것이어야 설치한다.
    team: ?[]const u8 = null,
    package: Package = .dmg,
    /// 있으면 깔린 버전을 Info.plist 가 아니라 이 실행 파일의 Go 빌드 기록(`vcs.time`)에서 읽는다 — 매일 쓰는 버전은 버전 번호가 늘 같다.
    go_executable: ?[]const u8 = null,
    /// zip 에 같이 든 명령줄 도구. `~/<cli_dir>/<cli>` 에 놓고 `~/.local/bin/<cli>` 로 잇는다.
    cli: ?[]const u8 = null,
    cli_dir: ?[]const u8 = null,
};

pub const Windows = struct {
    asset: []const u8,
    /// 설치 목록(Uninstall 키)의 DisplayName. 설치된 버전을 읽는 데 쓴다. zip 앱은 새로 깔 폴더 이름.
    display_name: []const u8,
    /// 설치 폴더 안의 실행 파일(`bin\\app.exe` 처럼 폴더 안쪽 경로도 된다). 돌고 있나 볼 때는 파일 이름만 쓴다.
    exe: []const u8,
    package: Package = .msi,
    /// 사용자별 MSI(`%LOCALAPPDATA%` 아래 설치) — 관리자 승인 없이 msiexec 를 띄운다. 승인으로 띄우면 다른 관리자 계정의 프로필에 깔릴 수 있다.
    per_user: bool = false,
    /// zip 앱이 깔려 있을 수 있는 폴더들(`%LOCALAPPDATA%` 같은 환경 변수를 쓴다). 새로 깔 때는 첫 번째.
    folders: []const []const u8 = &.{},
    /// zip 에 같이 든 명령줄 도구(설치 폴더 안).
    cli: ?[]const u8 = null,
};

pub const App = struct {
    id: []const u8,
    name: []const u8,
    tagline: []const u8 = "",
    /// 영어판 이름·소개. 비었으면 한국어 것을 쓴다.
    name_en: []const u8 = "",
    tagline_en: []const u8 = "",
    repo: []const u8 = "",
    /// 있으면 GitHub 대신 이 주소(`https://호스트`)의 업데이트 창구에서 최신 버전을 읽는다.
    channel: ?[]const u8 = null,
    /// 서명된 업데이트 매니페스트만 사용한다.
    manifest: bool = false,
    tag_prefix: []const u8 = "v",
    /// 받아 올 곳이 없는 앱(비공개 레포에서 손으로 지어 쓰는 것) — 깔려 있을 때만 줄이 서고 열기만 한다. 업데이트·설치·다른
    /// 기기 보고에 끼지 않는다.
    local: bool = false,
    /// 런처 자신. 화면 목록에 서지 않고, 새 버전이 나오면 묻지 않고 받아 제 번들을 바꿔 넣은 뒤 새 버전으로 다시 뜬다.
    launcher: bool = false,
    macos: ?MacOS = null,
    windows: ?Windows = null,

    pub fn selectableChannel(app: App) bool {
        return !app.local and !app.launcher and app.channel == null;
    }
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
        if (app.manifest and (!app.selectableChannel() or app.repo.len != 0)) return error.InvalidManifestApp;
        if (app.local) {
            if (app.channel != null or app.repo.len > 0 or app.windows != null) return error.InvalidLocalApp;
        } else if (app.channel) |c| {
            if (!validChannel(c)) return error.InvalidChannel;
        } else if (!app.manifest and !validRepo(app.repo)) return error.InvalidRepo;
        if (app.macos) |m| {
            try checkBundleName(m.bundle);
            if (!app.local and m.asset.len == 0) return error.InvalidAsset;
            if (m.bundle_id) |id| if (!validBundleId(id)) return error.InvalidBundleId;
            if (m.cli) |c| if (!plainName(c)) return error.InvalidCli;
            if (m.cli_dir) |d| if (!relativePath(d)) return error.InvalidCli;
            if (m.go_executable) |x| if (!plainName(x)) return error.InvalidExe;
        }
        if (app.windows) |w| {
            if (w.cli) |c| if (!plainName(c)) return error.InvalidCli;
        }
        if (app.windows) |w| if (w.exe.len == 0 or w.exe[0] == '\\' or std.mem.indexOfAny(u8, w.exe, "/:") != null or
            std.mem.indexOf(u8, w.exe, "..") != null or !std.mem.endsWith(u8, w.exe, ".exe")) return error.InvalidExe;
    }
    return cat;
}

/// `com.kasa.kasapet` 같은 역도메인 이름.
fn validBundleId(id: []const u8) bool {
    if (id.len == 0 or id.len > 120 or std.mem.indexOfScalar(u8, id, '.') == null) return false;
    for (id) |c| if (!(std.ascii.isAlphanumeric(c) or c == '.' or c == '-')) return false;
    return true;
}

fn validId(id: []const u8) bool {
    if (id.len == 0 or id.len > 40) return false;
    for (id) |c| if (!(std.ascii.isLower(c) or std.ascii.isDigit(c) or c == '-')) return false;
    return true;
}

/// 폴더 구분자·상위 폴더가 없는 이름 하나.
fn plainName(name: []const u8) bool {
    if (name.len == 0 or name.len > 80 or std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) return false;
    return std.mem.indexOfAny(u8, name, "/\\:\x00") == null;
}

/// `~` 아래의 상대 경로. 각 조각이 `plainName` 이어야 한다.
fn relativePath(path: []const u8) bool {
    if (path.len == 0 or path.len > 200) return false;
    var parts = std.mem.splitScalar(u8, path, '/');
    while (parts.next()) |part| if (!plainName(part)) return false;
    return true;
}

/// 창구는 https 호스트 하나 — 버전 주소가 그 뒤에 붙는다.
fn validChannel(url: []const u8) bool {
    if (!std.mem.startsWith(u8, url, "https://")) return false;
    const host = url["https://".len..];
    if (host.len == 0 or host.len > 100) return false;
    for (host) |c| if (!(std.ascii.isLower(c) or std.ascii.isDigit(c) or c == '-' or c == '.')) return false;
    return true;
}

fn validRepo(repo: []const u8) bool {
    const slash = std.mem.indexOfScalar(u8, repo, '/') orelse return false;
    if (slash == 0 or slash == repo.len - 1 or std.mem.indexOfScalarPos(u8, repo, slash + 1, '/') != null) return false;
    for (repo) |c| if (!(std.ascii.isAlphanumeric(c) or c == '-' or c == '_' or c == '.' or c == '/')) return false;
    return std.mem.indexOf(u8, repo, "..") == null;
}

/// 번들 이름은 설치 폴더 바로 아래의 `.app` 하나여야 한다 — 바꿔 넣기·이전 버전 지우기가 이 이름으로 경로를 짓는다.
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

/// 점으로 나눈 숫자 버전의 크기 비교. 숫자가 아닌 꼬리(`-beta` 등)는 무시한다.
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

test "버전 비교" {
    try std.testing.expectEqual(std.math.Order.lt, compareVersions("0.2.280", "0.2.286"));
    try std.testing.expectEqual(std.math.Order.gt, compareVersions("0.10.0", "0.9.9"));
    try std.testing.expectEqual(std.math.Order.eq, compareVersions("1.0", "1.0.0"));
}

test "창구는 https 호스트 하나" {
    try std.testing.expect(validChannel("https://update.kasa.page"));
    try std.testing.expect(!validChannel("http://update.kasa.page"));
    try std.testing.expect(!validChannel("https://update.kasa.page/"));
    try std.testing.expect(!validChannel("https://a@b.page"));
    try std.testing.expect(!validChannel("kasa-browser"));
}

test "번들 이름은 폴더 밖을 못 가리킨다" {
    try checkBundleName("KasaDesk.app");
    try std.testing.expectError(error.InvalidBundleName, checkBundleName("../x.app"));
    try std.testing.expectError(error.InvalidBundleName, checkBundleName(".app"));
    try std.testing.expectError(error.InvalidBundleName, checkBundleName("Kasa"));
}

test "로컬 앱은 받을 곳 없이 서고, 받을 곳·윈도우 버전은 달 수 없다" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const ok = try parse(arena,
        \\{"schema":"kasalauncher-catalog/1","apps":[{"id":"kasapet","name":"카사펫","local":true,
        \\"macos":{"bundle":"kasapet.app","bundle_id":"com.kasa.kasapet"}}]}
    );
    try std.testing.expect(ok.apps[0].local and ok.apps[0].macos.?.asset.len == 0);
    try std.testing.expectError(error.InvalidLocalApp, parse(arena,
        \\{"schema":"kasalauncher-catalog/1","apps":[{"id":"kasapet","name":"카사펫","local":true,"repo":"2rami/kasapet",
        \\"macos":{"bundle":"kasapet.app"}}]}
    ));
    try std.testing.expectError(error.InvalidAsset, parse(arena,
        \\{"schema":"kasalauncher-catalog/1","apps":[{"id":"kasapet","name":"카사펫","repo":"2rami/kasapet",
        \\"macos":{"bundle":"kasapet.app"}}]}
    ));
    try std.testing.expectError(error.InvalidBundleId, parse(arena,
        \\{"schema":"kasalauncher-catalog/1","apps":[{"id":"kasapet","name":"카사펫","local":true,
        \\"macos":{"bundle":"kasapet.app","bundle_id":"../x"}}]}
    ));
}
