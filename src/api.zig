//! C 창구 — 맥 Swift 화면이 정적 라이브러리로 붙여 쓴다(`include/kasalauncher.h`).
//! 상태는 JSON 문자열로 주고, 화면은 바쁠 때 짧게 다시 읽어 간다.
const std = @import("std");
const Io = std.Io;
const engine = @import("engine.zig");

const gpa = std.heap.c_allocator;

const Handle = struct {
    threaded: Io.Threaded,
    eng: *engine.Engine,
};

/// `options_json`: `{"apps_dir": "...", "cache_dir": "...", "home": "..."}` — apps_dir 은 비워 두면 기본 폴더.
export fn kl_create(options_json: ?[*:0]const u8) ?*Handle {
    return create(options_json) catch null;
}

fn create(options_json: ?[*:0]const u8) !*Handle {
    const Raw = struct { apps_dir: ?[]const u8 = null, cache_dir: []const u8, home: []const u8 };
    const text = std.mem.span(options_json orelse return error.MissingOptions);
    const parsed = try std.json.parseFromSlice(Raw, gpa, text, .{ .ignore_unknown_fields = true });
    defer parsed.deinit();

    const h = try gpa.create(Handle);
    errdefer gpa.destroy(h);
    h.threaded = .init(gpa, .{});
    errdefer h.threaded.deinit();
    h.eng = try engine.Engine.create(gpa, h.threaded.io(), .{
        .apps_dir = parsed.value.apps_dir,
        .cache_dir = parsed.value.cache_dir,
        .home = parsed.value.home,
    });
    errdefer h.eng.destroy();
    try h.eng.start();
    return h;
}

export fn kl_destroy(h: ?*Handle) void {
    const handle = h orelse return;
    handle.eng.destroy();
    handle.threaded.deinit();
    gpa.destroy(handle);
}

export fn kl_refresh(h: *Handle) void {
    h.eng.requestRefresh();
}

/// 0 이면 줄에 섰다.
export fn kl_install(h: *Handle, app_id: [*:0]const u8) c_int {
    h.eng.requestInstall(std.mem.span(app_id)) catch return -1;
    return 0;
}

/// 줄에 세운 앱 수.
export fn kl_install_all(h: *Handle) c_int {
    return @intCast(h.eng.requestInstallAll());
}

/// 돌려준 문자열은 `kl_free` 로 놓는다.
export fn kl_state_json(h: *Handle) ?[*:0]u8 {
    const json = h.eng.stateJson(gpa) catch return null;
    defer gpa.free(json);
    const out = gpa.allocSentinel(u8, json.len, 0) catch return null;
    @memcpy(out, json);
    return out.ptr;
}

export fn kl_free(s: ?[*:0]u8) void {
    const p = s orelse return;
    gpa.free(std.mem.span(p));
}
