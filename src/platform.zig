//! OS 갈래 — 엔진은 이 셋만 부른다: 설치된 판 찾기, 돌고 있나, 받은 파일 설치.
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
    /// macOS 는 번들 이름, Windows 는 설치 목록의 표시 이름.
    name: []const u8,
    team: ?[]const u8 = null,
};

pub fn spec(app: catalog.App) ?Spec {
    return switch (builtin.os.tag) {
        .macos => if (app.macos) |m| .{ .asset = m.asset, .name = m.bundle, .team = m.team } else null,
        .windows => if (app.windows) |w| .{ .asset = w.asset, .name = w.display_name } else null,
        else => null,
    };
}

pub const Installed = struct {
    dir: []const u8,
    version: []const u8,
};

const impl = switch (builtin.os.tag) {
    .macos => @import("macos.zig"),
    else => @import("unsupported.zig"),
};

pub fn findInstalled(arena: std.mem.Allocator, io: Io, dirs: []const []const u8, s: Spec) ?Installed {
    const got = impl.findInstalled(arena, io, dirs, s.name) orelse return null;
    return .{ .dir = got.dir, .version = got.version };
}

pub fn isRunning(gpa: std.mem.Allocator, io: Io, dir: []const u8, s: Spec) bool {
    const path = std.fmt.allocPrint(gpa, "{s}/{s}", .{ dir, s.name }) catch return false;
    defer gpa.free(path);
    return impl.isRunning(gpa, io, path);
}

pub fn install(gpa: std.mem.Allocator, io: Io, package: []const u8, s: Spec, dest_dir: []const u8, work_dir: []const u8) !void {
    return switch (builtin.os.tag) {
        .macos => impl.installDmg(gpa, io, .{ .dmg = package, .bundle = s.name, .team = s.team, .dest_dir = dest_dir, .work_dir = work_dir }),
        else => impl.install(gpa, io, package, s.name, dest_dir, work_dir),
    };
}
