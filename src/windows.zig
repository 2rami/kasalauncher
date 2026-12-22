//! Windows — 설치 목록(Uninstall 키)에서 버전 읽기, 실행 파일 이름으로 돌고 있나 보기, MSI·zip 설치.
//! 컴퓨터 전체 MSI 는 msiexec 를 관리자 승인(UAC)으로, 사용자별 MSI 는 승인 없이 띄운다. zip 앱(카사브라우저)은 사용자 폴더에 풀어
//! `BUILD.json` 이 적은 파일마다 SHA-256 을 맞춰 본 뒤 폴더째 바꿔 넣는다 — 그 묶음엔 코드 서명이 없어 이것이 마지막 문이다.
const std = @import("std");
const Io = std.Io;
const catalog = @import("catalog.zig");
const channel = @import("channel.zig");
const platform = @import("platform.zig");
const download = @import("download.zig");

const HKEY = *opaque {};
const HANDLE = *anyopaque;
const HKEY_CURRENT_USER: HKEY = @ptrFromInt(0x80000001);
const HKEY_LOCAL_MACHINE: HKEY = @ptrFromInt(0x80000002);
const KEY_READ: u32 = 0x20019;
const KEY_WOW64_64KEY: u32 = 0x0100;
const KEY_WOW64_32KEY: u32 = 0x0200;
const RRF_RT_REG_SZ: u32 = 0x00000002;

extern "advapi32" fn RegOpenKeyExW(key: HKEY, sub: [*:0]const u16, options: u32, sam: u32, out: *HKEY) callconv(.winapi) i32;
extern "advapi32" fn RegEnumKeyExW(key: HKEY, index: u32, name: [*]u16, name_len: *u32, reserved: ?*u32, class: ?[*]u16, class_len: ?*u32, time: ?*anyopaque) callconv(.winapi) i32;
extern "advapi32" fn RegGetValueW(key: HKEY, sub: ?[*:0]const u16, value: [*:0]const u16, flags: u32, kind: ?*u32, data: ?*anyopaque, size: ?*u32) callconv(.winapi) i32;
extern "advapi32" fn RegCloseKey(key: HKEY) callconv(.winapi) i32;
extern "msi" fn MsiOpenDatabaseW(path: [*:0]const u16, persist: ?[*:0]const u16, database: *u32) callconv(.winapi) u32;
extern "msi" fn MsiDatabaseOpenViewW(database: u32, query: [*:0]const u16, view: *u32) callconv(.winapi) u32;
extern "msi" fn MsiViewExecute(view: u32, record: u32) callconv(.winapi) u32;
extern "msi" fn MsiViewFetch(view: u32, record: *u32) callconv(.winapi) u32;
extern "msi" fn MsiRecordGetStringW(record: u32, field: u32, buf: [*]u16, len: *u32) callconv(.winapi) u32;
extern "msi" fn MsiCloseHandle(handle: u32) callconv(.winapi) u32;

const PROCESSENTRY32W = extern struct {
    dwSize: u32,
    cntUsage: u32,
    th32ProcessID: u32,
    th32DefaultHeapID: usize,
    th32ModuleID: u32,
    cntThreads: u32,
    th32ParentProcessID: u32,
    pcPriClassBase: i32,
    dwFlags: u32,
    szExeFile: [260]u16,
};
extern "kernel32" fn CreateToolhelp32Snapshot(flags: u32, pid: u32) callconv(.winapi) HANDLE;
extern "kernel32" fn Process32FirstW(snap: HANDLE, entry: *PROCESSENTRY32W) callconv(.winapi) i32;
extern "kernel32" fn Process32NextW(snap: HANDLE, entry: *PROCESSENTRY32W) callconv(.winapi) i32;
extern "kernel32" fn CloseHandle(h: HANDLE) callconv(.winapi) i32;
extern "kernel32" fn WaitForSingleObject(h: HANDLE, ms: u32) callconv(.winapi) u32;
extern "kernel32" fn GetExitCodeProcess(h: HANDLE, code: *u32) callconv(.winapi) i32;
extern "kernel32" fn GetLastError() callconv(.winapi) u32;
extern "kernel32" fn GetEnvironmentVariableW(name: [*:0]const u16, buf: [*]u16, size: u32) callconv(.winapi) u32;

const SHELLEXECUTEINFOW = extern struct {
    cbSize: u32 = @sizeOf(SHELLEXECUTEINFOW),
    fMask: u32 = 0,
    hwnd: ?*anyopaque = null,
    lpVerb: ?[*:0]const u16 = null,
    lpFile: ?[*:0]const u16 = null,
    lpParameters: ?[*:0]const u16 = null,
    lpDirectory: ?[*:0]const u16 = null,
    nShow: i32 = 0,
    hInstApp: ?*anyopaque = null,
    lpIDList: ?*anyopaque = null,
    lpClass: ?[*:0]const u16 = null,
    hkeyClass: ?*anyopaque = null,
    dwHotKey: u32 = 0,
    hIconOrMonitor: ?*anyopaque = null,
    hProcess: ?HANDLE = null,
};
extern "shell32" fn ShellExecuteExW(info: *SHELLEXECUTEINFOW) callconv(.winapi) i32;
const SEE_MASK_NOCLOSEPROCESS: u32 = 0x40;
const SEE_MASK_NOASYNC: u32 = 0x100;

pub const Installed = struct {
    dir: []const u8,
    version: []const u8,
};

const uninstall_key = std.unicode.utf8ToUtf16LeStringLiteral("Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall");

pub fn findInstalled(arena: std.mem.Allocator, io: Io, dirs: []const []const u8, s: platform.Spec) ?Installed {
    if (s.package == .zip) return findZipInstall(arena, io, dirs, s);
    return findRegistered(arena, io, s.name, s.manifest);
}

pub fn osVersion(arena: std.mem.Allocator) ![]const u8 {
    const peb = std.os.windows.peb();
    return std.fmt.allocPrint(arena, "{d}.{d}.{d}", .{ peb.OSMajorVersion, peb.OSMinorVersion, peb.OSBuildNumber });
}

/// zip 앱은 설치 목록에 없다 — 깔릴 만한 폴더의 `BUILD.json` 에서 커밋 시각을 읽는다. `dirs` 가 있으면(시험 격리) 그 안만 본다.
fn findZipInstall(arena: std.mem.Allocator, io: Io, dirs: []const []const u8, s: platform.Spec) ?Installed {
    const candidates = zipFolders(arena, dirs, s) catch return null;
    for (candidates) |folder| {
        const build_path = std.fmt.allocPrint(arena, "{s}\\BUILD.json", .{folder}) catch return null;
        const text = Io.Dir.cwd().readFileAlloc(io, build_path, arena, .limited(1024 * 1024)) catch continue;
        const b = std.json.parseFromSliceLeaky(Build, arena, withoutBom(text), .{ .ignore_unknown_fields = true }) catch continue;
        const version = channel.commitVersion(arena, b.source_time) catch continue;
        return .{ .dir = folder, .version = version };
    }
    return null;
}

fn zipFolders(arena: std.mem.Allocator, dirs: []const []const u8, s: platform.Spec) ![]const []const u8 {
    if (dirs.len > 0) return arena.dupe([]const u8, &.{try std.fmt.allocPrint(arena, "{s}\\{s}", .{ dirs[0], s.name })});
    var out: std.ArrayList([]const u8) = .empty;
    for (s.folders) |f| if (expandEnv(arena, f)) |x| try out.append(arena, x) else |_| {};
    return out.items;
}

/// 새로 깔 자리 — 시험 격리 폴더가 있으면 그 안, 없으면 카탈로그의 첫 폴더.
pub fn freshDest(arena: std.mem.Allocator, dirs: []const []const u8, s: platform.Spec) ![]const u8 {
    const folders = try zipFolders(arena, dirs, s);
    if (folders.len == 0) return error.NoInstallFolder;
    return folders[0];
}

/// `%NAME%` 를 그 환경 변수로 바꾼다. 없는 변수면 실패 — 엉뚱한 상대 경로에 깔지 않게.
fn expandEnv(arena: std.mem.Allocator, text: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < text.len) {
        if (text[i] == '%') if (std.mem.indexOfScalarPos(u8, text, i + 1, '%')) |end| {
            const name16 = try std.unicode.utf8ToUtf16LeAllocZ(arena, text[i + 1 .. end]);
            var buf: [512]u16 = undefined;
            const n = GetEnvironmentVariableW(name16, &buf, buf.len);
            if (n == 0 or n >= buf.len) return error.MissingVariable;
            try out.appendSlice(arena, try std.unicode.utf16LeToUtf8Alloc(arena, buf[0..n]));
            i = end + 1;
            continue;
        };
        try out.append(arena, text[i]);
        i += 1;
    }
    return out.items;
}

/// 같은 이름이 여럿 있으면(옛 설치가 남은 경우) 가장 높은 버전을 쓴다.
fn findRegistered(arena: std.mem.Allocator, io: Io, display_name: []const u8, signed_feed: bool) ?Installed {
    var best: ?Installed = null;
    const roots = [_]struct { root: HKEY, sam: u32 }{
        .{ .root = HKEY_CURRENT_USER, .sam = KEY_READ },
        .{ .root = HKEY_LOCAL_MACHINE, .sam = KEY_READ | KEY_WOW64_64KEY },
        .{ .root = HKEY_LOCAL_MACHINE, .sam = KEY_READ | KEY_WOW64_32KEY },
    };
    for (roots) |r| {
        var key: HKEY = undefined;
        if (RegOpenKeyExW(r.root, uninstall_key, 0, r.sam, &key) != 0) continue;
        defer _ = RegCloseKey(key);
        var index: u32 = 0;
        while (true) : (index += 1) {
            var name: [256:0]u16 = undefined;
            var len: u32 = name.len;
            if (RegEnumKeyExW(key, index, &name, &len, null, null, null, null) != 0) break;
            name[len] = 0;
            const sub: [*:0]const u16 = name[0..len :0];
            const shown = readString(arena, key, sub, "DisplayName") orelse continue;
            if (!std.mem.eql(u8, shown, display_name)) continue;
            const version = readString(arena, key, sub, "DisplayVersion") orelse if (signed_feed) "" else continue;
            const location = readString(arena, key, sub, "InstallLocation") orelse "";
            const dir = if (location.len > 0) location else iconDir(readString(arena, key, sub, "DisplayIcon")) orelse "";
            if (best == null or catalog.compareVersions(version, best.?.version) == .gt) {
                best = .{ .dir = std.mem.trimEnd(u8, dir, "\\"), .version = version };
            }
        }
    }
    if (best) |*b| if (b.dir.len == 0) {
        b.dir = guessDir(arena, io, display_name) orelse "";
    };
    return best;
}

/// 설치 폴더도 표시 아이콘도 안 남긴 MSI 는 흔한 자리(`Program Files\\이름`, `AppData\\Local\\Programs\\이름`)를 본다.
fn guessDir(arena: std.mem.Allocator, io: Io, display_name: []const u8) ?[]const u8 {
    for ([_]struct { env: [*:0]const u16, sub: []const u8 }{
        .{ .env = std.unicode.utf8ToUtf16LeStringLiteral("ProgramFiles"), .sub = "" },
        .{ .env = std.unicode.utf8ToUtf16LeStringLiteral("LOCALAPPDATA"), .sub = "\\Programs" },
    }) |c| {
        var buf: [512]u16 = undefined;
        const n = GetEnvironmentVariableW(c.env, &buf, buf.len);
        if (n == 0 or n >= buf.len) continue;
        const root = std.unicode.utf16LeToUtf8Alloc(arena, buf[0..n]) catch continue;
        const dir = std.fmt.allocPrint(arena, "{s}{s}\\{s}", .{ root, c.sub, display_name }) catch continue;
        Io.Dir.accessAbsolute(io, dir, .{}) catch continue;
        return dir;
    }
    return null;
}

/// 설치 폴더를 비워 둔 MSI 도 표시 아이콘(`…\app.exe,0`)은 남긴다 — 그 폴더를 쓴다.
fn iconDir(icon: ?[]const u8) ?[]const u8 {
    const raw = icon orelse return null;
    const path = std.mem.trim(u8, if (std.mem.lastIndexOfScalar(u8, raw, ',')) |c| raw[0..c] else raw, " \"");
    const slash = std.mem.lastIndexOfScalar(u8, path, '\\') orelse return null;
    if (!std.mem.endsWith(u8, path, ".exe")) return null;
    return path[0..slash];
}

fn readString(arena: std.mem.Allocator, key: HKEY, sub: [*:0]const u16, comptime value: []const u8) ?[]const u8 {
    const name = std.unicode.utf8ToUtf16LeStringLiteral(value);
    var buf: [1024]u16 = undefined;
    var size: u32 = @sizeOf(@TypeOf(buf));
    if (RegGetValueW(key, sub, name, RRF_RT_REG_SZ, null, &buf, &size) != 0) return null;
    const chars = size / 2;
    const text = buf[0..if (chars > 0 and buf[chars - 1] == 0) chars - 1 else chars];
    return std.unicode.utf16LeToUtf8Alloc(arena, text) catch null;
}

extern "kernel32" fn OpenProcess(access: u32, inherit: i32, pid: u32) callconv(.winapi) ?HANDLE;
extern "kernel32" fn QueryFullProcessImageNameW(process: HANDLE, flags: u32, name: [*]u16, size: *u32) callconv(.winapi) i32;
const PROCESS_QUERY_LIMITED_INFORMATION: u32 = 0x1000;

/// 실행 파일 이름으로 본다 — MSI 는 쓰는 중인 파일을 못 바꿔 재부팅을 요구한다. `within` 이 있으면 그 폴더에서 도는 것만 센다
/// (zip 앱은 여러 폴더에 깔릴 수 있어, 다른 자리의 같은 앱 때문에 이 자리 설치를 미루지 않게).
pub fn isRunning(gpa: std.mem.Allocator, io: Io, exe: []const u8, within: ?[]const u8) bool {
    _ = io;
    const want = std.unicode.utf8ToUtf16LeAlloc(gpa, exe) catch return false;
    defer gpa.free(want);
    const folder: ?[]u16 = if (within) |w| std.unicode.utf8ToUtf16LeAlloc(gpa, std.mem.trimEnd(u8, w, "\\")) catch return false else null;
    defer if (folder) |x| gpa.free(x);
    const snap = CreateToolhelp32Snapshot(0x2, 0);
    if (@intFromPtr(snap) == std.math.maxInt(usize)) return false;
    defer _ = CloseHandle(snap);
    var entry: PROCESSENTRY32W = undefined;
    entry.dwSize = @sizeOf(PROCESSENTRY32W);
    var ok = Process32FirstW(snap, &entry);
    while (ok != 0) : (ok = Process32NextW(snap, &entry)) {
        const name = std.mem.sliceTo(&entry.szExeFile, 0);
        if (!eqlIgnoreCaseUtf16(name, want)) continue;
        const dir = folder orelse return true;
        if (runsFrom(entry.th32ProcessID, dir)) return true;
    }
    return false;
}

fn runsFrom(pid: u32, dir: []const u16) bool {
    const process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid) orelse return false;
    defer _ = CloseHandle(process);
    var buf: [1024]u16 = undefined;
    var len: u32 = buf.len;
    if (QueryFullProcessImageNameW(process, 0, &buf, &len) == 0) return false;
    const path = buf[0..len];
    return path.len > dir.len and path[dir.len] == '\\' and eqlIgnoreCaseUtf16(path[0..dir.len], dir);
}

fn eqlIgnoreCaseUtf16(a: []const u16, b: []const u16) bool {
    if (a.len != b.len) return false;
    for (a, b) |x, y| {
        const lx = if (x < 128) std.ascii.toLower(@intCast(x)) else x;
        const ly = if (y < 128) std.ascii.toLower(@intCast(y)) else y;
        if (lx != ly) return false;
    }
    return true;
}

extern "kernel32" fn GetComputerNameW(buf: [*]u16, size: *u32) callconv(.winapi) i32;

pub fn openUrl(gpa: std.mem.Allocator, io: Io, url: []const u8) !void {
    _ = io;
    const url16 = try std.unicode.utf8ToUtf16LeAllocZ(gpa, url);
    defer gpa.free(url16);
    var info: SHELLEXECUTEINFOW = .{
        .lpVerb = std.unicode.utf8ToUtf16LeStringLiteral("open"),
        .lpFile = url16,
        .nShow = 1,
    };
    if (ShellExecuteExW(&info) == 0) return error.CommandFailed;
}

pub fn deviceName(arena: std.mem.Allocator, io: Io) []const u8 {
    _ = io;
    var buf: [64]u16 = undefined;
    var len: u32 = buf.len;
    if (GetComputerNameW(&buf, &len) == 0) return "Windows";
    return std.unicode.utf16LeToUtf8Alloc(arena, buf[0..len]) catch "Windows";
}

pub fn install(gpa: std.mem.Allocator, io: Io, s: platform.Spec, t: platform.Target) !void {
    return switch (s.package) {
        .zip => installZip(gpa, io, t.package, t.dest_dir),
        else => installMsi(gpa, t.package, s.per_user, t.expected_version),
    };
}

pub fn askSelfUpdate(gpa: std.mem.Allocator, io: Io, home: []const u8, dir: []const u8, s: platform.Spec) !void {
    _ = home;
    const path = try std.fmt.allocPrint(gpa, "{s}\\{s}", .{ dir, s.cli orelse return error.NoCli });
    defer gpa.free(path);
    const result = try std.process.run(gpa, io, .{ .argv = &.{ path, "command", "{\"name\":\"update.check\"}" } });
    defer gpa.free(result.stdout);
    defer gpa.free(result.stderr);
    if (!result.term.success()) return error.CommandFailed;
}

/// zip 을 `<dest>.next` 에 풀고 `BUILD.json` 을 맞춘 뒤 `<dest>` ↔ `<dest>.previous` 로 바꿔 넣는다(카사브라우저
/// `install-osr-windows.ps1` 과 같은 검사·같은 자리). 등록 기록 `registration-before` 는 기기의 것이라 새 버전으로 옮긴다.
fn installZip(gpa: std.mem.Allocator, io: Io, zip: []const u8, dest_in: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const dest = std.mem.trimEnd(u8, dest_in, "\\");
    if (dest.len < 4) return error.InvalidPath;
    const parent = std.fs.path.dirnameWindows(dest) orelse return error.InvalidPath;
    const leaf = std.fs.path.basenameWindows(dest);
    try Io.Dir.cwd().createDirPath(io, parent);
    var parent_dir = try Io.Dir.openDirAbsolute(io, parent, .{});
    defer parent_dir.close(io);

    const next_leaf = try std.fmt.allocPrint(arena, "{s}.next", .{leaf});
    const previous_leaf = try std.fmt.allocPrint(arena, "{s}.previous", .{leaf});
    const next = try std.fmt.allocPrint(arena, "{s}\\{s}", .{ parent, next_leaf });
    try parent_dir.deleteTree(io, next_leaf);
    try parent_dir.createDirPath(io, next_leaf);
    const tar = try std.process.run(arena, io, .{ .argv = &.{ "C:\\Windows\\System32\\tar.exe", "-xf", zip, "-C", next } });
    if (!tar.term.success()) return error.UnpackFailed;
    try verifyBuild(arena, io, next);

    const record = "registration-before";
    const in_dest = try std.fmt.allocPrint(arena, "{s}\\{s}\\state.json", .{ dest, record });
    const in_previous = try std.fmt.allocPrint(arena, "{s}\\{s}\\{s}\\state.json", .{ parent, previous_leaf, record });
    const record_in_dest = if (Io.Dir.accessAbsolute(io, in_dest, .{})) |_| true else |_| false;
    if (!record_in_dest) if (Io.Dir.accessAbsolute(io, in_previous, .{})) |_| {
        try renameRetry(io, try std.fmt.allocPrint(arena, "{s}\\{s}\\{s}", .{ parent, previous_leaf, record }), try std.fmt.allocPrint(arena, "{s}\\{s}", .{ next, record }));
    } else |_| {};

    const had_old = if (Io.Dir.accessAbsolute(io, dest, .{})) |_| true else |_| false;
    if (had_old) {
        try parent_dir.deleteTree(io, previous_leaf);
        try renameRetry(io, dest, try std.fmt.allocPrint(arena, "{s}\\{s}", .{ parent, previous_leaf }));
    }
    renameRetry(io, next, dest) catch |err| {
        if (had_old) renameRetry(io, try std.fmt.allocPrint(arena, "{s}\\{s}", .{ parent, previous_leaf }), dest) catch {};
        return err;
    };
    if (record_in_dest) renameRetry(io, try std.fmt.allocPrint(arena, "{s}\\{s}\\{s}", .{ parent, previous_leaf, record }), try std.fmt.allocPrint(arena, "{s}\\{s}", .{ dest, record })) catch {};
}

/// 막 푼 파일은 백신·색인이 잠깐 쥐고 있어 이름 바꾸기가 실패할 수 있다 — 조금씩 기다리며 다시 한다.
fn renameRetry(io: Io, from: []const u8, to: []const u8) !void {
    var attempt: usize = 0;
    while (true) : (attempt += 1) {
        Io.Dir.renameAbsolute(from, to, io) catch |err| {
            if (attempt >= 10) return err;
            io.sleep(.fromMilliseconds(300), .awake) catch return err;
            continue;
        };
        return;
    }
}

/// Windows PowerShell 5.1 이 쓴 JSON 은 앞에 UTF-8 BOM 이 붙는다 — Zig JSON 은 그 세 바이트에서 멈춘다.
fn withoutBom(text: []const u8) []const u8 {
    return if (std.mem.startsWith(u8, text, "\xEF\xBB\xBF")) text[3..] else text;
}

const Build = struct {
    source_time: []const u8 = "",
    os: []const u8 = "",
    arch: []const u8 = "",
    go_tags: ?[]const u8 = null,
    files: std.json.ArrayHashMap([]const u8) = .{},
};

/// 묶음은 만든 그대로만 깐다 — `BUILD.json` 이 적은 파일마다 SHA-256 이 맞아야 하고, 시험용(e2e) 버전은 받지 않는다.
fn verifyBuild(arena: std.mem.Allocator, io: Io, folder: []const u8) !void {
    const text = Io.Dir.cwd().readFileAlloc(io, try std.fmt.allocPrint(arena, "{s}\\BUILD.json", .{folder}), arena, .limited(4 * 1024 * 1024)) catch return error.BuildRecordMissing;
    const b = std.json.parseFromSliceLeaky(Build, arena, withoutBom(text), .{ .ignore_unknown_fields = true }) catch return error.BuildRecordMissing;
    if (!std.mem.eql(u8, b.os, "windows") or !std.mem.eql(u8, b.arch, "amd64")) return error.WrongPlatform;
    if (b.go_tags) |tags| {
        var it = std.mem.splitScalar(u8, tags, ',');
        while (it.next()) |tag| if (std.mem.eql(u8, std.mem.trim(u8, tag, " "), "e2e")) return error.TestBuild;
    }
    if (b.files.map.count() == 0) return error.BuildRecordMissing;
    var it = b.files.map.iterator();
    while (it.next()) |entry| {
        const name = entry.key_ptr.*;
        if (name.len == 0 or std.mem.indexOf(u8, name, "..") != null or std.mem.indexOfScalar(u8, name, ':') != null or name[0] == '\\' or name[0] == '/') return error.ChecksumMismatch;
        const path = try std.fmt.allocPrint(arena, "{s}\\{s}", .{ folder, name });
        const got = try download.fileSha256(io, path);
        const hex = std.fmt.bytesToHex(got, .lower);
        if (!std.ascii.eqlIgnoreCase(&hex, entry.value_ptr.*)) return error.ChecksumMismatch;
    }
}

/// `msiexec /i … /qn /norestart` 를 띄우고 끝날 때까지 기다린다. 컴퓨터 전체 설치면 관리자 승인으로.
fn installMsi(gpa: std.mem.Allocator, msi: []const u8, per_user: bool, expected_version: ?[]const u8) !void {
    if (std.mem.indexOfScalar(u8, msi, '"') != null) return error.InvalidPath;
    if (expected_version) |want| try checkMsiVersion(gpa, msi, want);
    const params = try std.fmt.allocPrint(gpa, "/i \"{s}\" /qn /norestart", .{msi});
    defer gpa.free(params);
    const params16 = try std.unicode.utf8ToUtf16LeAllocZ(gpa, params);
    defer gpa.free(params16);
    var info: SHELLEXECUTEINFOW = .{
        .fMask = SEE_MASK_NOCLOSEPROCESS | SEE_MASK_NOASYNC,
        .lpVerb = if (per_user) null else std.unicode.utf8ToUtf16LeStringLiteral("runas"),
        .lpFile = std.unicode.utf8ToUtf16LeStringLiteral("msiexec.exe"),
        .lpParameters = params16,
    };
    if (ShellExecuteExW(&info) == 0) {
        return if (GetLastError() == 1223) error.ElevationDeclined else error.CommandFailed;
    }
    const process = info.hProcess orelse return error.CommandFailed;
    defer _ = CloseHandle(process);
    _ = WaitForSingleObject(process, 0xFFFFFFFF);
    var code: u32 = 1;
    if (GetExitCodeProcess(process, &code) == 0) return error.CommandFailed;
    switch (code) {
        0, 3010 => {},
        1602 => return error.ElevationDeclined,
        1618 => return error.InstallerBusy,
        else => return error.CommandFailed,
    }
}

fn checkMsiVersion(gpa: std.mem.Allocator, msi: []const u8, want: []const u8) !void {
    const path = try std.unicode.utf8ToUtf16LeAllocZ(gpa, msi);
    defer gpa.free(path);
    var database: u32 = undefined;
    if (MsiOpenDatabaseW(path, null, &database) != 0) return error.PackageVersionMismatch;
    defer _ = MsiCloseHandle(database);
    const query = std.unicode.utf8ToUtf16LeStringLiteral("SELECT `Value` FROM `Property` WHERE `Property` = 'ProductVersion'");
    var view: u32 = undefined;
    if (MsiDatabaseOpenViewW(database, query, &view) != 0) return error.PackageVersionMismatch;
    defer _ = MsiCloseHandle(view);
    var record: u32 = undefined;
    if (MsiViewExecute(view, 0) != 0 or MsiViewFetch(view, &record) != 0) return error.PackageVersionMismatch;
    defer _ = MsiCloseHandle(record);
    var buf: [64]u16 = undefined;
    var len: u32 = buf.len;
    if (MsiRecordGetStringW(record, 1, &buf, &len) != 0) return error.PackageVersionMismatch;
    var utf8: [64]u8 = undefined;
    const n = std.unicode.utf16LeToUtf8(&utf8, buf[0..len]) catch return error.PackageVersionMismatch;
    // MSI ProductVersion은 사전 릴리스나 빌드 접미사를 표현하지 못한다.
    const end = std.mem.indexOfAny(u8, want, "-+") orelse want.len;
    if (!std.mem.eql(u8, utf8[0..n], want[0..end])) return error.PackageVersionMismatch;
}
