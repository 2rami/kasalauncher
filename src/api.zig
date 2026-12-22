//! C 창구 — 맥 Swift 화면이 정적 라이브러리로 붙여 쓴다(`include/kasalauncher.h`).
//! 상태는 JSON 문자열로 주고, 화면은 바쁠 때 짧게 다시 읽어 간다.
const std = @import("std");
const Io = std.Io;
const engine = @import("engine.zig");
const fleet = @import("fleet.zig");
const platform = @import("platform.zig");
const brand = @import("brand.zig");
const catalog = @import("catalog.zig");

const gpa = std.heap.c_allocator;

const Handle = struct {
    threaded: Io.Threaded,
    eng: *engine.Engine,
    fleet: *fleet.Fleet,
};

/// `options_json`: `{"apps_dir", "cache_dir", "config_dir", "home", "gateway"}` — apps_dir 은 비워 두면 기본 폴더,
/// gateway 는 비워 두면 카사 관문.
export fn kl_create(options_json: ?[*:0]const u8) ?*Handle {
    return create(options_json) catch null;
}

fn create(options_json: ?[*:0]const u8) !*Handle {
    const Raw = struct {
        apps_dir: ?[]const u8 = null,
        cache_dir: []const u8,
        config_dir: []const u8,
        home: []const u8,
        gateway: ?[]const u8 = null,
        /// 화면 언어(`ko`·`en`…). 맥 화면이 시스템 언어로 골라 넘긴다.
        lang: ?[]const u8 = null,
        /// 돌고 있는 런처 `.app` — 맥 화면이 `Bundle.main` 으로 넘긴다. 있어야 스스로 업데이트한다.
        self_bundle: ?[]const u8 = null,
    };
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
        .config_dir = parsed.value.config_dir,
        .home = parsed.value.home,
        .lang = brand.detect(parsed.value.lang),
        .self_bundle = parsed.value.self_bundle,
    });
    errdefer h.eng.destroy();
    var names: std.heap.ArenaAllocator = .init(gpa);
    defer names.deinit();
    h.fleet = try fleet.Fleet.create(gpa, h.threaded.io(), h.eng, .{
        .gateway = parsed.value.gateway orelse fleet.default_gateway,
        .config_dir = parsed.value.config_dir,
        .device_name = platform.deviceName(names.allocator(), h.threaded.io()),
    });
    errdefer h.fleet.destroy();
    try h.eng.start();
    try h.fleet.start();
    return h;
}

export fn kl_destroy(h: ?*Handle) void {
    const handle = h orelse return;
    handle.fleet.destroy();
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

export fn kl_set_channel(h: *Handle, app_id: [*:0]const u8, channel_name: [*:0]const u8) c_int {
    const selected = std.meta.stringToEnum(catalog.ReleaseChannel, std.mem.span(channel_name)) orelse return -1;
    h.eng.setChannel(std.mem.span(app_id), selected) catch return -1;
    return 0;
}

/// 줄에 세운 앱 수.
export fn kl_install_all(h: *Handle) c_int {
    return @intCast(h.eng.requestInstallAll());
}

/// `provider`: "google" 또는 "github". 시스템 브라우저가 열린다.
export fn kl_login(h: *Handle, provider: [*:0]const u8) c_int {
    const p = std.meta.stringToEnum(fleet.Provider, std.mem.span(provider)) orelse return -1;
    h.fleet.requestLogin(p);
    return 0;
}

export fn kl_cancel_login(h: *Handle) void {
    h.fleet.cancelLogin();
}

export fn kl_logout(h: *Handle) void {
    h.fleet.logout();
}

/// 그 기기에 업데이트를 맡긴다. `app_id` 가 NULL 이면 그 기기의 업데이트 전부. 0 이면 보낼 줄에 섰다.
export fn kl_remote_install(h: *Handle, device_id: [*:0]const u8, app_id: ?[*:0]const u8) c_int {
    h.fleet.requestRemoteInstall(std.mem.span(device_id), if (app_id) |a| std.mem.span(a) else null) catch return -1;
    return 0;
}

/// 이 기기와 연결된 내 기기 전부를 업데이트한다. 맡긴 기기 수.
export fn kl_install_everywhere(h: *Handle) c_int {
    return @intCast(h.fleet.requestEverywhere());
}

/// 도는(또는 막 켠) 카사텀의 설정 창을 연다.
export fn kl_kasaterm_settings(h: *Handle) void {
    h.eng.openKasatermSettings();
}

/// 돌려준 문자열은 `kl_free` 로 놓는다.
export fn kl_state_json(h: *Handle) ?[*:0]u8 {
    const json = h.eng.stateJson(gpa) catch return null;
    defer gpa.free(json);
    const out = gpa.allocSentinel(u8, json.len, 0) catch return null;
    @memcpy(out, json);
    return out.ptr;
}

/// 빌드에 박힌 브랜드(이름·색·문구) 원문. 놓지 않는다.
export fn kl_brand_json() [*:0]const u8 {
    return brand.json;
}

export fn kl_free(s: ?[*:0]u8) void {
    const p = s orelse return;
    gpa.free(std.mem.span(p));
}
