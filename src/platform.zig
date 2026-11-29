//! OS 갈래 — 엔진은 이것만 부른다: 설치된 판 찾기, 돌고 있나, 받은 파일 설치, 스스로 업데이트하는 앱 깨우기.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const catalog = @import("catalog.zig");

pub const os_key = switch (builtin.os.tag) {
    .macos => "macos",
    .windows => "windows",
    else => "other",
};

pub const Spec = struct {
    asset: []const u8,
    /// macOS 는 번들 이름, Windows 는 설치 목록의 표시 이름(zip 앱은 새로 깔 폴더 이름).
    name: []const u8,
    team: ?[]const u8 = null,
    /// Windows 의 실행 파일 이름.
    exe: []const u8 = "",
    package: catalog.Package = .dmg,
    per_user: bool = false,
    go_executable: ?[]const u8 = null,
    cli: ?[]const u8 = null,
    cli_dir: ?[]const u8 = null,
    data_dir: ?[]const u8 = null,
    folders: []const []const u8 = &.{},
};

pub fn spec(app: catalog.App) ?Spec {
    return switch (builtin.os.tag) {
        .macos => if (app.macos) |m| .{
            .asset = m.asset,
            .name = m.bundle,
            .team = m.team,
            .package = m.package,
            .go_executable = m.go_executable,
            .cli = m.cli,
            .cli_dir = m.cli_dir,
            .data_dir = m.data_dir,
        } else null,
        .windows => if (app.windows) |w| .{
            .asset = w.asset,
            .name = w.display_name,
            .exe = w.exe,
            .package = w.package,
            .per_user = w.per_user,
            .cli = w.cli,
            .data_dir = w.data_dir,
            .folders = w.folders,
        } else null,
        else => null,
    };
}

pub const Installed = struct {
    dir: []const u8,
    version: []const u8,
};

const impl = switch (builtin.os.tag) {
    .macos => @import("macos.zig"),
    .windows => @import("windows.zig"),
    else => @import("unsupported.zig"),
};

pub fn findInstalled(arena: std.mem.Allocator, io: Io, dirs: []const []const u8, s: Spec) ?Installed {
    const got = impl.findInstalled(arena, io, dirs, s) orelse return null;
    return .{ .dir = got.dir, .version = got.version };
}

pub fn isRunning(gpa: std.mem.Allocator, io: Io, dir: []const u8, s: Spec) bool {
    if (builtin.os.tag == .windows) return impl.isRunning(gpa, io, std.fs.path.basenameWindows(s.exe), if (s.package == .zip) dir else null);
    const path = appPath(gpa, dir, s) catch return false;
    defer gpa.free(path);
    return impl.isRunning(gpa, io, path);
}

/// 깔린 앱 자체의 경로 — 화면이 아이콘을 읽고 앱을 연다. macOS 는 `.app`, Windows 는 실행 파일.
pub fn appPath(gpa: std.mem.Allocator, dir: []const u8, s: Spec) ![]u8 {
    return if (builtin.os.tag == .windows)
        std.fmt.allocPrint(gpa, "{s}\\{s}", .{ dir, s.exe })
    else
        std.fmt.allocPrint(gpa, "{s}/{s}", .{ dir, s.name });
}

pub fn openUrl(gpa: std.mem.Allocator, io: Io, url: []const u8) !void {
    return impl.openUrl(gpa, io, url);
}

pub fn deviceName(arena: std.mem.Allocator, io: Io) []const u8 {
    return impl.deviceName(arena, io);
}

/// 아직 안 깐 앱을 둘 자리. macOS 는 `.app` 을 넣을 폴더, Windows zip 앱은 앱 폴더 자체.
pub fn freshDest(arena: std.mem.Allocator, dirs: []const []const u8, s: Spec, default_dest: []const u8) ![]const u8 {
    if (builtin.os.tag == .windows and s.package == .zip) return impl.freshDest(arena, dirs, s);
    return default_dest;
}

pub const Target = struct {
    package: []const u8,
    dest_dir: []const u8,
    work_dir: []const u8,
    home: []const u8,
};

pub fn install(gpa: std.mem.Allocator, io: Io, s: Spec, t: Target) !void {
    return impl.install(gpa, io, s, t);
}

/// 창구 앱이 스스로 업데이트하도록 창구 설정(`update.json`)이 이미 놓여 있나.
pub fn hasUpdateConfig(io: Io, home: []const u8, s: Spec) bool {
    var buf: [1024]u8 = undefined;
    const p = impl.updateConfigPath(&buf, home, s) catch return false;
    Io.Dir.accessAbsolute(io, p, .{}) catch return false;
    return true;
}

/// 창구 설정을 놓는다. 앱은 켤 때 읽으니 다음에 켤 때부터 스스로 업데이트한다. 이미 있으면 그대로 둔다 — 사람이 고친 주소를 덮지 않는다.
pub fn ensureUpdateConfig(gpa: std.mem.Allocator, io: Io, home: []const u8, s: Spec, url: []const u8, token: []const u8) !void {
    if (s.data_dir == null or hasUpdateConfig(io, home, s)) return;
    var buf: [1024]u8 = undefined;
    const p = try impl.updateConfigPath(&buf, home, s);
    Io.Dir.cwd().createDirPath(io, std.fs.path.dirname(p) orelse return) catch {};
    const body = try std.json.Stringify.valueAlloc(gpa, .{ .url = url, .token = token }, .{});
    defer gpa.free(body);
    try writePrivate(io, p, body);
}

/// 돌고 있는 앱에게 지금 업데이트를 확인하라고 한다. 바꿔 끼우기는 앱이 아무도 안 쓸 때 스스로 한다.
pub fn askSelfUpdate(gpa: std.mem.Allocator, io: Io, home: []const u8, dir: []const u8, s: Spec) !void {
    return impl.askSelfUpdate(gpa, io, home, dir, s);
}

/// 임시 파일에 쓰고 이름을 바꾼다. 맥은 0600 — 토큰이 든 파일을 다른 사용자가 못 읽게.
pub fn writePrivate(io: Io, p: []const u8, data: []const u8) !void {
    var tmp_buf: [1100]u8 = undefined;
    const tmp = try std.fmt.bufPrint(&tmp_buf, "{s}.tmp", .{p});
    const permissions: Io.File.Permissions = if (builtin.os.tag == .windows) .default_file else .fromMode(0o600);
    const file = try Io.Dir.cwd().createFile(io, tmp, .{ .permissions = permissions });
    {
        defer file.close(io);
        var wbuf: [1024]u8 = undefined;
        var w = file.writer(io, &wbuf);
        try w.interface.writeAll(data);
        try w.interface.flush();
    }
    try Io.Dir.cwd().rename(tmp, Io.Dir.cwd(), p, io);
}
