//! `kasalauncher-cli status|install <id>|install-all` — 화면 없이 엔진을 그대로 돌린다.
//! `KASALAUNCHER_APPS_DIR` 를 주면 그 폴더만 보고 거기에 설치한다(시험할 때 실제 앱을 건드리지 않는다).
const std = @import("std");
const Io = std.Io;
const engine = @import("engine.zig");

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const cmd = if (args.len > 1) args[1] else "status";

    const home = init.environ_map.get("HOME") orelse init.environ_map.get("USERPROFILE") orelse return error.NoHome;
    const cache = init.environ_map.get("KASALAUNCHER_CACHE_DIR") orelse if (init.environ_map.get("LOCALAPPDATA")) |local|
        try std.fmt.allocPrint(init.arena.allocator(), "{s}\\KasaLauncher", .{local})
    else
        try std.fmt.allocPrint(init.arena.allocator(), "{s}/Library/Caches/KasaLauncher", .{home});
    const e = try engine.Engine.create(gpa, io, .{
        .apps_dir = init.environ_map.get("KASALAUNCHER_APPS_DIR"),
        .cache_dir = cache,
        .home = home,
    });
    defer e.destroy();

    e.refresh();
    if (std.mem.eql(u8, cmd, "install") or std.mem.eql(u8, cmd, "install-all")) {
        if (std.mem.eql(u8, cmd, "install")) {
            if (args.len < 3) return error.MissingAppId;
            try e.requestInstall(args[2]);
        } else _ = e.requestInstallAll();
        try e.start();
        while (busy(e)) try io.sleep(.fromMilliseconds(200), .awake);
    }

    const json = try e.stateJson(gpa);
    defer gpa.free(json);
    var buf: [4096]u8 = undefined;
    var out = Io.File.stdout().writer(io, &buf);
    try out.interface.print("{s}\n", .{json});
    try out.interface.flush();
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
