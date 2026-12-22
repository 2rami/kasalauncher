//! macOS — 설치된 버전 읽기, 실행 중인지 보기, dmg·zip 에서 `.app` 을 꺼내 바꿔 넣기.
//! 도구는 절대 경로로 부른다 — 라이브러리로 실릴 때는 PATH 가 비어 있을 수 있다.
const std = @import("std");
const Io = std.Io;
const catalog = @import("catalog.zig");
const channel = @import("channel.zig");
const platform = @import("platform.zig");

pub const Installed = struct {
    dir: []const u8,
    version: []const u8,
};

pub fn findInstalled(arena: std.mem.Allocator, io: Io, dirs: []const []const u8, s: platform.Spec) ?Installed {
    for (dirs) |dir| {
        const plist = std.fmt.allocPrint(arena, "{s}/{s}/Contents/Info.plist", .{ dir, s.name }) catch return null;
        Io.Dir.accessAbsolute(io, plist, .{}) catch {
            if (s.manifest) {
                const path = platform.appPath(arena, dir, s) catch return null;
                if (Io.Dir.accessAbsolute(io, path, .{})) |_| return .{ .dir = dir, .version = "" } else |_| {}
            }
            continue;
        };
        if (s.go_executable) |exe| {
            const bin = std.fmt.allocPrint(arena, "{s}/{s}/Contents/MacOS/{s}", .{ dir, s.name, exe }) catch return null;
            const stamp = goBuildTime(arena, io, bin) catch continue;
            return .{ .dir = dir, .version = channel.commitVersion(arena, stamp) catch continue };
        }
        return .{ .dir = dir, .version = bundleVersion(arena, io, plist) orelse if (s.manifest) "" else continue };
    }
    return null;
}

pub fn osVersion(arena: std.mem.Allocator, io: Io) ![]const u8 {
    return std.mem.trim(u8, try runOk(arena, io, &.{ "/usr/bin/sw_vers", "-productVersion" }), " \r\n\t");
}

fn bundleVersion(arena: std.mem.Allocator, io: Io, plist: []const u8) ?[]const u8 {
    const out = runOk(arena, io, &.{ "/usr/bin/plutil", "-extract", "CFBundleShortVersionString", "raw", "-o", "-", plist }) catch return null;
    const version = std.mem.trim(u8, out, " \r\n\t");
    return if (version.len == 0) null else version;
}

const CFTypeRef = *const anyopaque;
extern "c" fn CFStringCreateWithBytes(alloc: ?CFTypeRef, bytes: [*]const u8, len: isize, encoding: u32, external: u8) ?CFTypeRef;
extern "c" fn LSCopyApplicationURLsForBundleIdentifier(bundle_id: CFTypeRef, out_error: ?*?CFTypeRef) ?CFTypeRef;
extern "c" fn CFArrayGetCount(array: CFTypeRef) isize;
extern "c" fn CFArrayGetValueAtIndex(array: CFTypeRef, index: isize) CFTypeRef;
extern "c" fn CFURLGetFileSystemRepresentation(url: CFTypeRef, resolve: u8, buf: [*]u8, len: isize) u8;
extern "c" fn CFRelease(cf: CFTypeRef) void;
const utf8_encoding: u32 = 0x08000100;

/// 응용 프로그램 폴더 밖의 앱 — LaunchServices 가 아는 그 번들 id 의 앱 중 이름이 `s.name` 인 것. 지은 자리(`build/bin`)에서
/// 띄워 쓰는 앱은 Spotlight 가 안 훑어 `mdfind` 로는 못 찾는다.
pub fn locate(arena: std.mem.Allocator, io: Io, bundle_id: []const u8, s: platform.Spec) ?Installed {
    const id = CFStringCreateWithBytes(null, bundle_id.ptr, @intCast(bundle_id.len), utf8_encoding, 0) orelse return null;
    defer CFRelease(id);
    const urls = LSCopyApplicationURLsForBundleIdentifier(id, null) orelse return null;
    defer CFRelease(urls);
    var i: isize = 0;
    while (i < CFArrayGetCount(urls)) : (i += 1) {
        var buf: [1024]u8 = undefined;
        if (CFURLGetFileSystemRepresentation(CFArrayGetValueAtIndex(urls, i), 1, &buf, buf.len) == 0) continue;
        const path = std.mem.sliceTo(&buf, 0);
        if (!std.mem.eql(u8, std.fs.path.basename(path), s.name)) continue;
        const dir = arena.dupe(u8, std.fs.path.dirname(path) orelse continue) catch return null;
        const plist = std.fmt.allocPrint(arena, "{s}/{s}/Contents/Info.plist", .{ dir, s.name }) catch return null;
        return .{ .dir = dir, .version = bundleVersion(arena, io, plist) orelse continue };
    }
    return null;
}

/// Go 실행 파일에 박힌 빌드 기록의 `vcs.time=` 값. 파일을 조각으로 읽으며 찾는다 — 조각 경계에 걸린 표식도 놓치지 않게 꼬리를 겹친다.
pub fn goBuildTime(arena: std.mem.Allocator, io: Io, path: []const u8) ![]const u8 {
    const marker = "vcs.time=";
    const file = try Io.Dir.openFileAbsolute(io, path, .{});
    defer file.close(io);
    var rbuf: [64 * 1024]u8 = undefined;
    var fr = file.reader(io, &rbuf);
    var window: [256 * 1024 + 64]u8 = undefined;
    var kept: usize = 0;
    while (true) {
        const n = try fr.interface.readSliceShort(window[kept .. kept + 256 * 1024]);
        if (n == 0) return error.NoBuildTime;
        const have = window[0 .. kept + n];
        if (std.mem.indexOf(u8, have, marker)) |at| {
            const start = at + marker.len;
            if (have.len - start >= 40) {
                const end = std.mem.indexOfAnyPos(u8, have, start, "\n\x00") orelse return error.NoBuildTime;
                return arena.dupe(u8, have[start..end]);
            }
        }
        const tail = @min(have.len, 64);
        std.mem.copyForwards(u8, window[0..tail], have[have.len - tail ..]);
        kept = tail;
    }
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

pub fn install(gpa: std.mem.Allocator, io: Io, s: platform.Spec, t: platform.Target) !void {
    const opts: InstallOptions = .{ .dmg = t.package, .bundle = s.name, .team = s.team, .dest_dir = t.dest_dir, .work_dir = t.work_dir, .expected_version = t.expected_version };
    switch (s.package) {
        .zip => {
            try installZipApp(gpa, io, opts);
            if (s.cli) |cli| try placeCli(gpa, io, t, cli, s.cli_dir orelse return error.InvalidCli);
        },
        else => try installDmg(gpa, io, opts),
    }
}

pub fn askSelfUpdate(gpa: std.mem.Allocator, io: Io, home: []const u8, dir: []const u8, s: platform.Spec) !void {
    _ = dir;
    const cli = s.cli orelse return error.NoCli;
    const path = try std.fmt.allocPrint(gpa, "{s}/{s}/{s}", .{ home, s.cli_dir orelse return error.NoCli, cli });
    defer gpa.free(path);
    const result = try std.process.run(gpa, io, .{ .argv = &.{ path, "command", "{\"name\":\"update.check\"}" } });
    defer gpa.free(result.stdout);
    defer gpa.free(result.stderr);
    if (!result.term.success()) return error.CommandFailed;
}

/// zip 의 `.app` 을 풀어 서명 팀을 보고 바꿔 넣는다(이전 버전은 `.이름.app.previous`).
fn installZipApp(gpa: std.mem.Allocator, io: Io, opts: InstallOptions) !void {
    try catalog.checkBundleName(opts.bundle);
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try Io.Dir.cwd().createDirPath(io, opts.work_dir);
    var work = try Io.Dir.openDirAbsolute(io, opts.work_dir, .{});
    defer work.close(io);
    try work.deleteTree(io, "unzip");
    const out = try std.fmt.allocPrint(arena, "{s}/unzip", .{opts.work_dir});
    _ = try runOk(arena, io, &.{ "/usr/bin/ditto", "-x", "-k", opts.dmg, out });
    const src = try std.fmt.allocPrint(arena, "{s}/{s}", .{ out, opts.bundle });
    Io.Dir.accessAbsolute(io, src, .{}) catch return error.BundleNotInImage;
    if (opts.team) |team| try checkSignature(arena, io, src, team);
    try swapInto(arena, io, src, opts);
}

/// zip 에 같이 든 명령줄 도구를 `~/<cli_dir>/` 에 놓고 `~/.local/bin/` 에서 잇는다. 그 자리에 사람이 둔 진짜 파일이 있으면 건드리지 않는다.
fn placeCli(gpa: std.mem.Allocator, io: Io, t: platform.Target, cli: []const u8, cli_dir: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const src = try std.fmt.allocPrint(arena, "{s}/unzip/{s}", .{ t.work_dir, cli });
    Io.Dir.accessAbsolute(io, src, .{}) catch return;
    const dir = try std.fmt.allocPrint(arena, "{s}/{s}", .{ t.home, cli_dir });
    try Io.Dir.cwd().createDirPath(io, dir);
    const dest = try std.fmt.allocPrint(arena, "{s}/{s}", .{ dir, cli });
    const next = try std.fmt.allocPrint(arena, "{s}.new", .{dest});
    _ = try runOk(arena, io, &.{ "/usr/bin/ditto", src, next });
    try Io.Dir.renameAbsolute(next, dest, io);

    const bin = try std.fmt.allocPrint(arena, "{s}/.local/bin", .{t.home});
    try Io.Dir.cwd().createDirPath(io, bin);
    const link = try std.fmt.allocPrint(arena, "{s}/{s}", .{ bin, cli });
    var target_buf: [1024]u8 = undefined;
    if (Io.Dir.cwd().readLink(io, link, &target_buf)) |len| {
        if (std.mem.eql(u8, target_buf[0..len], dest)) return;
    } else |err| switch (err) {
        error.FileNotFound => {},
        else => return,
    }
    Io.Dir.cwd().deleteFile(io, link) catch {};
    try Io.Dir.cwd().symLink(io, dest, link, .{});
}

pub const InstallOptions = struct {
    dmg: []const u8,
    bundle: []const u8,
    team: ?[]const u8,
    dest_dir: []const u8,
    /// 이 앱 전용 작업 폴더. 디스크 이미지를 여기 붙인다.
    work_dir: []const u8,
    expected_version: ?[]const u8 = null,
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

    try swapInto(arena, io, src, opts);
}

/// `src` 의 앱을 설치 자리 옆에 복사해 서명을 다시 보고, 이전 버전을 `.이름.app.previous` 로 비켜 놓은 뒤 이름을 바꿔 넣는다.
fn swapInto(arena: std.mem.Allocator, io: Io, src: []const u8, opts: InstallOptions) !void {
    try Io.Dir.cwd().createDirPath(io, opts.dest_dir);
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
    if (opts.expected_version) |want| {
        const plist = try std.fs.path.join(arena, &.{ incoming, "Contents", "Info.plist" });
        const got = bundleVersion(arena, io, plist) orelse return error.PackageVersionMismatch;
        if (!std.mem.eql(u8, got, want)) return error.PackageVersionMismatch;
    }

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
