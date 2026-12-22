//! `kasalauncher-cli` — 화면 없이 엔진과 내 기기 묶음을 그대로 돌린다.
//!
//!   status | install <id> | install-all | channel <id> [stable|preview]
//!   login google|github     시스템 브라우저로 로그인하고 끝날 때까지 기다린다
//!   login-password <계정>   비밀번호는 표준 입력 첫 줄(시험 관문·비밀번호 계정)
//!   logout
//!   agent [초]              이 기기 버전을 올리고 맡겨진 일을 받는다. 바뀔 때마다 상태 한 줄
//!   remote-install <기기 id> [앱 id]
//!
//! `KASALAUNCHER_APPS_DIR` 를 주면 그 폴더만 보고 거기에 설치한다(시험할 때 실제 앱을 건드리지 않는다).
//! `KASALAUNCHER_CONFIG_DIR`·`KASALAUNCHER_GATEWAY` 로 로그인 자리와 관문을 바꾼다.
const std = @import("std");
const Io = std.Io;
const engine = @import("engine.zig");
const fleet = @import("fleet.zig");
const platform = @import("platform.zig");
const brand = @import("brand.zig");
const catalog = @import("catalog.zig");
const builtin = @import("builtin");

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    const cmd = if (args.len > 1) args[1] else "status";
    const env = init.environ_map;

    const home = env.get("HOME") orelse env.get("USERPROFILE") orelse return error.NoHome;
    const local: ?[]const u8 = if (builtin.os.tag == .windows) env.get("LOCALAPPDATA") orelse home else null;
    const cache = env.get("KASALAUNCHER_CACHE_DIR") orelse if (local) |l|
        try std.fmt.allocPrint(arena, "{s}\\KasaLauncher", .{l})
    else
        try std.fmt.allocPrint(arena, "{s}/Library/Caches/KasaLauncher", .{home});
    const config = env.get("KASALAUNCHER_CONFIG_DIR") orelse if (local) |l|
        try std.fmt.allocPrint(arena, "{s}\\KasaLauncher", .{l})
    else
        try std.fmt.allocPrint(arena, "{s}/Library/Application Support/KasaLauncher", .{home});
    const e = try engine.Engine.create(gpa, io, .{
        .apps_dir = env.get("KASALAUNCHER_APPS_DIR"),
        .cache_dir = cache,
        .config_dir = config,
        .home = home,
        .lang = brand.detect(env.get("KASALAUNCHER_LANG") orelse env.get("LANG")),
    });
    defer e.destroy();
    var buf: [4096]u8 = undefined;
    var out = Io.File.stdout().writer(io, &buf);
    const w = &out.interface;
    if (std.mem.eql(u8, cmd, "channel")) {
        if (args.len < 3) return error.MissingAppId;
        if (args.len > 4) return error.InvalidArguments;
        const chosen = if (args.len == 4)
            std.meta.stringToEnum(catalog.ReleaseChannel, args[3]) orelse return error.InvalidChannel
        else
            null;
        if (chosen) |selected| try e.setChannel(args[2], selected);
        const selected = try e.getChannel(args[2]);
        try w.print("{s}\n", .{@tagName(selected)});
        return w.flush();
    }
    const f = try fleet.Fleet.create(gpa, io, e, .{
        .gateway = env.get("KASALAUNCHER_GATEWAY") orelse fleet.default_gateway,
        .config_dir = config,
        .device_name = env.get("KASALAUNCHER_DEVICE_NAME") orelse platform.deviceName(arena, io),
    });
    defer f.destroy();

    if (std.mem.eql(u8, cmd, "login")) {
        const provider = std.meta.stringToEnum(fleet.Provider, if (args.len > 2) args[2] else "") orelse return error.UnknownProvider;
        f.requestLogin(provider);
        try f.start();
        while (true) {
            f.mutex.lockUncancelable(io);
            const state = f.state;
            const message = try arena.dupe(u8, f.message.get());
            f.mutex.unlock(io);
            switch (state) {
                .signing_in => try io.sleep(.fromMilliseconds(200), .awake),
                .signed_in => {
                    try w.print("{s}\n", .{e.look.t("done_title")});
                    return w.flush();
                },
                .signed_out => {
                    try w.print("{s}\n", .{if (message.len > 0) message else e.look.t("login_failed")});
                    try w.flush();
                    std.process.exit(1);
                },
            }
        }
    }
    if (std.mem.eql(u8, cmd, "login-password")) {
        if (args.len < 3) return error.MissingAccount;
        var in_buf: [1024]u8 = undefined;
        var in = Io.File.stdin().reader(io, &in_buf);
        const line = (try in.interface.takeDelimiter('\n')) orelse "";
        try f.loginPassword(args[2], std.mem.trim(u8, line, " \r\n"));
        try w.print("{s}\n", .{e.look.t("done_title")});
        return w.flush();
    }
    if (std.mem.eql(u8, cmd, "logout")) {
        f.logout();
        try f.start();
        while (!logoutSent(f)) try io.sleep(.fromMilliseconds(100), .awake);
        try w.print("{s}\n", .{e.look.t("signed_out")});
        return w.flush();
    }
    if (std.mem.eql(u8, cmd, "remote-install")) {
        if (args.len < 3) return error.MissingDevice;
        try f.requestRemoteInstall(args[2], if (args.len > 3) args[3] else null);
        try f.start();
        while (!f.outboxEmpty()) try io.sleep(.fromMilliseconds(100), .awake);
        try io.sleep(.fromMilliseconds(300), .awake);
        return printState(gpa, e, w);
    }
    if (std.mem.eql(u8, cmd, "agent")) {
        const seconds: i64 = if (args.len > 2) try std.fmt.parseInt(i64, args[2], 10) else std.math.maxInt(i32);
        try e.start();
        try f.start();
        var last: u64 = 0;
        var waited: i64 = 0;
        while (waited < seconds * 1000) : (waited += 250) {
            const json = try e.stateJson(gpa);
            defer gpa.free(json);
            const hash = std.hash.Wyhash.hash(0, json);
            if (hash != last) {
                last = hash;
                try w.print("{s}\n", .{json});
                try w.flush();
            }
            try io.sleep(.fromMilliseconds(250), .awake);
        }
        return;
    }

    e.refresh();
    if (std.mem.eql(u8, cmd, "install") or std.mem.eql(u8, cmd, "install-all")) {
        if (std.mem.eql(u8, cmd, "install")) {
            if (args.len < 3) return error.MissingAppId;
            try e.requestInstall(args[2]);
        } else _ = e.requestInstallAll();
        try e.start();
        while (busy(e)) try io.sleep(.fromMilliseconds(200), .awake);
    }
    return printState(gpa, e, w);
}

fn printState(gpa: std.mem.Allocator, e: *engine.Engine, w: *Io.Writer) !void {
    const json = try e.stateJson(gpa);
    defer gpa.free(json);
    try w.print("{s}\n", .{json});
    try w.flush();
}

fn logoutSent(f: *fleet.Fleet) bool {
    f.mutex.lockUncancelable(f.io);
    defer f.mutex.unlock(f.io);
    return f.logout_token.len == 0;
}

fn busy(e: *engine.Engine) bool {
    e.mutex.lockUncancelable(e.io);
    defer e.mutex.unlock(e.io);
    if (e.queue_len > 0 or e.refresh_wanted or e.checking) return true;
    for (e.apps) |s| switch (s.phase) {
        .idle, .waiting_quit => {},
        else => return true,
    };
    return false;
}
