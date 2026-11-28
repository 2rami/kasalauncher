//! Windows — 설치 목록(Uninstall 키)에서 판 읽기, 실행 파일 이름으로 돌고 있나 보기, MSI 설치.
//! 카사 앱의 MSI 는 컴퓨터 전체 설치라 msiexec 를 관리자 승인(UAC)으로 띄운다.
const std = @import("std");
const Io = std.Io;
const catalog = @import("catalog.zig");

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

/// 같은 이름이 여럿 있으면(옛 설치가 남은 경우) 가장 높은 판을 쓴다.
pub fn findInstalled(arena: std.mem.Allocator, io: Io, dirs: []const []const u8, display_name: []const u8) ?Installed {
    _ = dirs;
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
            const version = readString(arena, key, sub, "DisplayVersion") orelse continue;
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

/// 실행 파일 이름으로 본다 — MSI 는 쓰는 중인 파일을 못 바꿔 재부팅을 요구한다.
pub fn isRunning(gpa: std.mem.Allocator, io: Io, exe: []const u8) bool {
    _ = io;
    const want = std.unicode.utf8ToUtf16LeAlloc(gpa, exe) catch return false;
    defer gpa.free(want);
    const snap = CreateToolhelp32Snapshot(0x2, 0);
    if (@intFromPtr(snap) == std.math.maxInt(usize)) return false;
    defer _ = CloseHandle(snap);
    var entry: PROCESSENTRY32W = undefined;
    entry.dwSize = @sizeOf(PROCESSENTRY32W);
    var ok = Process32FirstW(snap, &entry);
    while (ok != 0) : (ok = Process32NextW(snap, &entry)) {
        const name = std.mem.sliceTo(&entry.szExeFile, 0);
        if (eqlIgnoreCaseUtf16(name, want)) return true;
    }
    return false;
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

/// 관리자 승인으로 `msiexec /i … /qn /norestart` 를 띄우고 끝날 때까지 기다린다.
pub fn install(gpa: std.mem.Allocator, io: Io, msi: []const u8) !void {
    _ = io;
    if (std.mem.indexOfScalar(u8, msi, '"') != null) return error.InvalidPath;
    const params = try std.fmt.allocPrint(gpa, "/i \"{s}\" /qn /norestart", .{msi});
    defer gpa.free(params);
    const params16 = try std.unicode.utf8ToUtf16LeAllocZ(gpa, params);
    defer gpa.free(params16);
    var info: SHELLEXECUTEINFOW = .{
        .fMask = SEE_MASK_NOCLOSEPROCESS | SEE_MASK_NOASYNC,
        .lpVerb = std.unicode.utf8ToUtf16LeStringLiteral("runas"),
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
