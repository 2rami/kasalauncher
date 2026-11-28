//! macOS — 설치된 판 읽기, 실행 중인지 보기, dmg 에서 `.app` 을 꺼내 바꿔 넣기.
//! 도구는 절대 경로로 부른다 — 라이브러리로 실릴 때는 PATH 가 비어 있을 수 있다.
const std = @import("std");
const Io = std.Io;
const catalog = @import("catalog.zig");

pub const Installed = struct {
    dir: []const u8,
    version: []const u8,
};

pub fn findInstalled(arena: std.mem.Allocator, io: Io, dirs: []const []const u8, bundle: []const u8) ?Installed {
    for (dirs) |dir| {
        const plist = std.fmt.allocPrint(arena, "{s}/{s}/Contents/Info.plist", .{ dir, bundle }) catch return null;
        Io.Dir.accessAbsolute(io, plist, .{}) catch continue;
        const out = runOk(arena, io, &.{ "/usr/bin/plutil", "-extract", "CFBundleShortVersionString", "raw", "-o", "-", plist }) catch continue;
        const version = std.mem.trim(u8, out, " \r\n\t");
        if (version.len == 0) continue;
        return .{ .dir = dir, .version = version };
    }
    return null;
}

pub fn openUrl(gpa: std.mem.Allocator, io: Io, url: []const u8) !void {
    const result = try std.process.run(gpa, io, .{ .argv = &.{ "/usr/bin/open", url } });
    defer gpa.free(result.stdout);
    defer gpa.free(result.stderr);
    if (!result.term.success()) return error.CommandFailed;
}

/// 「시스템 설정 → 일반 → 정보」의 이름. 다른 기기 화면에 이 이름으로 뜬다.
pub fn deviceName(arena: std.mem.Allocator, io: Io) []const u8 {
    const out = runOk(arena, io, &.{ "/usr/sbin/scutil", "--get", "ComputerName" }) catch return "Mac";
    const name = std.mem.trim(u8, out, " \r\n\t");
    return if (name.len > 0) name else "Mac";
}

/// 그 번들 안의 실행 파일이 돌고 있나. 돌고 있으면 바꿔 넣지 않는다.
pub fn isRunning(gpa: std.mem.Allocator, io: Io, app_path: []const u8) bool {
    const pattern = std.fmt.allocPrint(gpa, "{s}/Contents/MacOS/", .{app_path}) catch return false;
    defer gpa.free(pattern);
    const result = std.process.run(gpa, io, .{ .argv = &.{ "/usr/bin/pgrep", "-f", pattern } }) catch return false;
    defer gpa.free(result.stdout);
    defer gpa.free(result.stderr);
    return result.term.success();
}

pub const InstallOptions = struct {
    dmg: []const u8,
    bundle: []const u8,
    team: ?[]const u8,
    dest_dir: []const u8,
    /// 이 앱 전용 작업 폴더. 디스크 이미지를 여기 붙인다.
    work_dir: []const u8,
};

pub fn installDmg(gpa: std.mem.Allocator, io: Io, opts: InstallOptions) !void {
    try catalog.checkBundleName(opts.bundle);
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    try Io.Dir.cwd().createDirPath(io, opts.work_dir);
    try Io.Dir.cwd().createDirPath(io, opts.dest_dir);
    const mount = try std.fmt.allocPrint(arena, "{s}/mnt", .{opts.work_dir});
    detach(arena, io, mount);
    _ = try runOk(arena, io, &.{ "/usr/bin/hdiutil", "attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount, opts.dmg });
    defer detach(arena, io, mount);

    const src = try std.fmt.allocPrint(arena, "{s}/{s}", .{ mount, opts.bundle });
    Io.Dir.accessAbsolute(io, src, .{}) catch return error.BundleNotInImage;
    if (opts.team) |team| try checkSignature(arena, io, src, team);

    var dest = try Io.Dir.openDirAbsolute(io, opts.dest_dir, .{});
    defer dest.close(io);
    const incoming_name = try std.fmt.allocPrint(arena, ".{s}.incoming", .{opts.bundle});
    const previous_name = try std.fmt.allocPrint(arena, ".{s}.previous", .{opts.bundle});
    try dest.deleteTree(io, incoming_name);

    const incoming = try std.fmt.allocPrint(arena, "{s}/{s}", .{ opts.dest_dir, incoming_name });
    const previous = try std.fmt.allocPrint(arena, "{s}/{s}", .{ opts.dest_dir, previous_name });
    const target = try std.fmt.allocPrint(arena, "{s}/{s}", .{ opts.dest_dir, opts.bundle });
    _ = try runOk(arena, io, &.{ "/usr/bin/ditto", src, incoming });
    if (opts.team) |team| try checkSignature(arena, io, incoming, team);

    const had_old = if (Io.Dir.accessAbsolute(io, target, .{})) |_| true else |_| false;
    if (had_old) {
        try dest.deleteTree(io, previous_name);
        try Io.Dir.renameAbsolute(target, previous, io);
    }
    Io.Dir.renameAbsolute(incoming, target, io) catch |err| {
        if (had_old) Io.Dir.renameAbsolute(previous, target, io) catch {};
        return err;
    };
}

fn checkSignature(arena: std.mem.Allocator, io: Io, app: []const u8, team: []const u8) !void {
    _ = runOk(arena, io, &.{ "/usr/bin/codesign", "--verify", "--strict", "--deep", app }) catch return error.SignatureInvalid;
    const result = try std.process.run(arena, io, .{ .argv = &.{ "/usr/bin/codesign", "-dv", "--verbose=2", app } });
    const want = try std.fmt.allocPrint(arena, "TeamIdentifier={s}\n", .{team});
    if (std.mem.indexOf(u8, result.stderr, want) == null) return error.WrongSigningTeam;
}

fn detach(arena: std.mem.Allocator, io: Io, mount: []const u8) void {
    Io.Dir.accessAbsolute(io, mount, .{}) catch return;
    _ = std.process.run(arena, io, .{ .argv = &.{ "/usr/bin/hdiutil", "detach", "-force", "-quiet", mount } }) catch {};
}

fn runOk(arena: std.mem.Allocator, io: Io, argv: []const []const u8) ![]u8 {
    const result = try std.process.run(arena, io, .{ .argv = argv });
    if (!result.term.success()) return error.CommandFailed;
    return result.stdout;
}
