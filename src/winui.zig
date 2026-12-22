//! Windows 화면 — 알림 영역 아이콘과, 누르면 작업 표시줄 위에 뜨는 판. 맥 버전(`macos/Sources`)과 같은 모양을
//! GDI+ 로 그린다. 엔진은 같은 프로세스에서 돌고, 판은 엔진 상태(JSON)를 짧게 다시 읽어 그린다.
const std = @import("std");
const Io = std.Io;
const w = @import("w32.zig");
const engine = @import("engine.zig");
const fleet = @import("fleet.zig");
const platform = @import("platform.zig");
const brand = @import("brand.zig");
const catalog = @import("catalog.zig");

const L = std.unicode.utf8ToUtf16LeStringLiteral;
const class_name = L("KasaLauncherPanel");
const tray_msg = w.WM_APP + 1;
const show_msg = w.WM_APP + 2;
const timer_poll = 1;
const font_face = L("Malgun Gothic");

const AppView = struct {
    id: []const u8,
    name: []const u8,
    tagline: []const u8,
    installed: ?[]const u8 = null,
    latest: ?[]const u8 = null,
    status: engine.Status,
    phase: engine.Phase,
    channel: ?catalog.ReleaseChannel = null,
    progress: ?f64 = null,
    size: u64 = 0,
    path: ?[]const u8 = null,
    message: []const u8 = "",

    fn busy(a: AppView) bool {
        return a.phase != .idle and a.phase != .waiting_quit;
    }
};

/// 다른 기기의 앱 하나 — 그 기기 런처가 관문에 올린 그대로다.
const RemoteApp = struct {
    id: []const u8,
    name: []const u8,
    installed: ?[]const u8 = null,
    latest: ?[]const u8 = null,
    status: []const u8 = "",
    phase: []const u8 = "idle",
    progress: f64 = 0,
    message: []const u8 = "",

    fn waitsForUpdate(a: RemoteApp) bool {
        return std.mem.eql(u8, a.status, "update_available") and std.mem.eql(u8, a.phase, "idle");
    }
    fn busy(a: RemoteApp) bool {
        return !std.mem.eql(u8, a.phase, "idle") and !std.mem.eql(u8, a.phase, "waiting_quit");
    }
};

const DeviceView = struct {
    device_id: []const u8,
    name: []const u8,
    os: []const u8 = "",
    online: bool = false,
    current: bool = false,
    apps: []RemoteApp = &.{},

    fn updates(d: DeviceView) usize {
        var n: usize = 0;
        for (d.apps) |a| if (a.waitsForUpdate()) {
            n += 1;
        };
        return n;
    }
    fn working(d: DeviceView) ?RemoteApp {
        for (d.apps) |a| if (a.busy()) return a;
        return null;
    }
};

const FleetView = struct {
    state: []const u8 = "signed_out",
    name: []const u8 = "",
    message: []const u8 = "",
    device_name: []const u8 = "",
    devices: []DeviceView = &.{},

    fn signedIn(f: FleetView) bool {
        return std.mem.eql(u8, f.state, "signed_in");
    }
    fn signingIn(f: FleetView) bool {
        return std.mem.eql(u8, f.state, "signing_in");
    }
    fn others(f: FleetView) usize {
        var n: usize = 0;
        for (f.devices) |d| if (!d.current) {
            n += 1;
        };
        return n;
    }
};

const StateView = struct {
    os: []const u8,
    checking: bool,
    checked_at_ms: i64,
    @"error": []const u8,
    apps: []AppView,
    fleet: ?FleetView = null,
    /// 카사텀을 꺼도 도는 셸들. 셸을 쥐는 프로세스가 없으면 null.
    kasaterm_shells: ?[]const []const u8 = null,

    fn shells(s: StateView) usize {
        return if (s.kasaterm_shells) |ids| ids.len else 0;
    }

    /// 연결된 다른 기기에서 기다리는 업데이트 수.
    fn remoteUpdates(s: StateView) usize {
        const f = s.fleet orelse return 0;
        if (!f.signedIn()) return 0;
        var n: usize = 0;
        for (f.devices) |d| if (!d.current and d.online) {
            n += d.updates();
        };
        return n;
    }
    fn remoteBusy(s: StateView) bool {
        const f = s.fleet orelse return false;
        if (f.signingIn()) return true;
        for (f.devices) |d| if (!d.current and d.working() != null) return true;
        return false;
    }

    fn updates(s: StateView) usize {
        var n: usize = 0;
        for (s.apps) |a| if (a.status == .update_available) {
            n += 1;
        };
        return n;
    }
    fn busy(s: StateView) bool {
        if (s.checking) return true;
        for (s.apps) |a| if (a.busy()) return true;
        return false;
    }
    fn anyBusyApp(s: StateView) bool {
        for (s.apps) |a| if (a.busy()) return true;
        return false;
    }
    fn anyUnknown(s: StateView) bool {
        for (s.apps) |a| if (a.status == .unknown) return true;
        return false;
    }
    fn waiting(s: StateView) bool {
        for (s.apps) |a| if (a.phase == .waiting_quit) return true;
        return false;
    }
};

/// 색은 브랜드(`brand/brand.json`)의 [밝은, 어두운] 쌍에서. 옅은 겹(강조·경고 바탕, 구분선)은 그 색에 투명도를 얹어 만든다.
const Palette = struct {
    bg: u32,
    card: u32,
    card_hover: u32,
    text: u32,
    sub: u32,
    accent: u32,
    accent_hover: u32,
    accent_soft: u32,
    hairline: u32,
    good: u32,
    warn: u32,
    warn_soft: u32,
    button: u32,
    mark_top: u32,
    mark_bottom: u32,

    fn from(look: brand.Brand, dark: bool) Palette {
        const i: usize = if (dark) 1 else 0;
        const c = look.colors;
        const pick = struct {
            fn of(pair: brand.Pair, at: usize) u32 {
                return brand.argb(pair[at]) catch 0xFFFF00FF;
            }
        }.of;
        const rgb = struct {
            fn with(alpha: u32, color: u32) u32 {
                return (alpha << 24) | (color & 0xFFFFFF);
            }
        }.with;
        return .{
            .bg = pick(c.background, i),
            .card = pick(c.card, i),
            .card_hover = pick(c.card_hover, i),
            .text = pick(c.text, i),
            .sub = pick(c.subtext, i),
            .accent = pick(c.accent, i),
            .accent_hover = pick(c.accent_hover, i),
            .accent_soft = rgb(if (dark) 0x24 else 0x1A, pick(c.accent, i)),
            .hairline = rgb(0x14, pick(c.text, i)),
            .good = pick(c.good, i),
            .warn = pick(c.warn, i),
            .warn_soft = rgb(if (dark) 0x1F else 0x1A, pick(c.warn, i)),
            .button = pick(c.button, i),
            .mark_top = pick(c.mark_top, i),
            .mark_bottom = pick(c.mark_bottom, i),
        };
    }
};

const Action = union(enum) { refresh, update_all, everywhere, install: usize, channel: usize, row: usize, menu, kasaterm_menu, device_install: usize, login_google, login_github, cancel_login, open_terms, open_privacy };
const Hit = struct { rect: w.RectF, action: Action };

const Ui = struct {
    gpa: std.mem.Allocator,
    io: Io,
    eng: *engine.Engine,
    fleet: *fleet.Fleet,
    look: brand.Brand,
    palettes: [2]Palette,
    /// 로그인 단추 로고 — Google, GitHub(밝은 판), GitHub(어두운 판).
    logos: [3]?*w.GpBitmap = .{ null, null, null },
    app_icons: [app_icon_ids.len]?*w.GpBitmap = @splat(null),
    launcher_icon: ?*w.GpBitmap = null,
    title_text: [:0]const u16 = L(""),
    menu_open_text: [:0]const u16 = L(""),
    menu_quit_text: [:0]const u16 = L(""),
    menu_logout_text: [:0]const u16 = L(""),
    menu_check_text: [:0]const u16 = L(""),
    menu_login_text: [:0]const u16 = L(""),
    menu_terms_text: [:0]const u16 = L(""),
    menu_privacy_text: [:0]const u16 = L(""),
    hwnd: w.HWND = undefined,
    raw: []u8 = &.{},
    parsed: ?std.json.Parsed(StateView) = null,
    dpi: u32 = 96,
    dark: bool = false,
    mouse: w.POINT = .{ .x = -1, .y = -1 },
    tracking: bool = false,
    hits: [40]Hit = undefined,
    hit_count: usize = 0,
    hover: ?Action = null,
    tray_added: bool = false,
    tray_v4: bool = false,
    tray_badge: ?bool = null,
    tray_shells: usize = 0,
    tray_icon: ?w.HICON = null,
    icons: std.StringHashMapUnmanaged(?w.HICON) = .empty,
    hidden_at_ms: i64 = 0,
    menu_open: bool = false,
    taskbar_created: u32 = 0,

    fn s(self: *const Ui, v: f32) f32 {
        return v * @as(f32, @floatFromInt(self.dpi)) / 96.0;
    }
    fn pal(self: *const Ui) Palette {
        return self.palettes[if (self.dark) 1 else 0];
    }
    fn state(self: *const Ui) ?StateView {
        return if (self.parsed) |p| p.value else null;
    }
    fn nowMs(self: *const Ui) i64 {
        return Io.Timestamp.now(self.io, .real).toMilliseconds();
    }
};

var ui: Ui = undefined;

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;

    // 설정 자리를 따로 준 시험 실행은 사람의 런처와 나란히 뜬다.
    const isolated = init.environ_map.get("KASALAUNCHER_CONFIG_DIR") != null;
    const mutex = if (isolated) null else w.CreateMutexW(null, 0, L("Local\\KasaLauncher"));
    if (mutex != null and w.GetLastError() == w.ERROR_ALREADY_EXISTS) {
        if (w.FindWindowW(class_name, null)) |other| _ = w.PostMessageW(other, show_msg, 0, 0);
        return;
    }

    var token: usize = 0;
    if (w.GdiplusStartup(&token, &.{}, null) != 0) return error.GdiplusUnavailable;

    const home = init.environ_map.get("USERPROFILE") orelse return error.NoHome;
    const local = init.environ_map.get("LOCALAPPDATA") orelse home;
    const cache = init.environ_map.get("KASALAUNCHER_CACHE_DIR") orelse try std.fmt.allocPrint(init.arena.allocator(), "{s}\\KasaLauncher", .{local});
    const config = init.environ_map.get("KASALAUNCHER_CONFIG_DIR") orelse try std.fmt.allocPrint(init.arena.allocator(), "{s}\\KasaLauncher", .{local});
    const lang_hint = init.environ_map.get("KASALAUNCHER_LANG") orelse (if ((GetUserDefaultUILanguage() & 0x3FF) == 0x12) "ko" else "en");
    const eng = try engine.Engine.create(gpa, io, .{ .cache_dir = cache, .config_dir = config, .home = home, .lang = brand.detect(lang_hint) });
    defer eng.destroy();
    const fl = try fleet.Fleet.create(gpa, io, eng, .{
        .gateway = init.environ_map.get("KASALAUNCHER_GATEWAY") orelse fleet.default_gateway,
        .config_dir = config,
        .device_name = platform.deviceName(init.arena.allocator(), io),
    });
    defer fl.destroy();
    try eng.start();
    try fl.start();

    const look = eng.look;
    ui = .{ .gpa = gpa, .io = io, .eng = eng, .fleet = fl, .look = look, .palettes = .{ Palette.from(look, false), Palette.from(look, true) } };
    const a = init.arena.allocator();
    ui.title_text = try std.unicode.utf8ToUtf16LeAllocZ(a, look.t("name"));
    var label_buf: [160]u8 = undefined;
    ui.menu_open_text = try std.unicode.utf8ToUtf16LeAllocZ(a, look.f(&label_buf, "open_app", &.{look.t("name")}));
    ui.menu_quit_text = try std.unicode.utf8ToUtf16LeAllocZ(a, look.f(&label_buf, "quit_app", &.{look.t("name")}));
    ui.menu_logout_text = try std.unicode.utf8ToUtf16LeAllocZ(a, look.f(&label_buf, "sign_out_of", &.{look.t("account")}));
    ui.menu_check_text = try std.unicode.utf8ToUtf16LeAllocZ(a, look.t("check_again"));
    ui.menu_login_text = try std.unicode.utf8ToUtf16LeAllocZ(a, look.t("open_at_login"));
    ui.menu_terms_text = try std.unicode.utf8ToUtf16LeAllocZ(a, look.t("terms_of_service"));
    ui.menu_privacy_text = try std.unicode.utf8ToUtf16LeAllocZ(a, look.t("privacy_policy"));
    loadLogos();
    readTheme();
    const inst = w.GetModuleHandleW(null);
    _ = w.RegisterClassExW(&.{
        .style = w.CS_DBLCLKS | w.CS_DROPSHADOW,
        .lpfnWndProc = wndProc,
        .hInstance = inst,
        .hCursor = w.LoadCursorW(null, w.IDC_ARROW),
        .lpszClassName = class_name,
    });
    ui.hwnd = w.CreateWindowExW(w.WS_EX_TOOLWINDOW | w.WS_EX_TOPMOST, class_name, ui.title_text, w.WS_POPUP, 0, 0, 372, 400, null, null, inst, null) orelse return error.NoWindow;
    ui.dpi = w.GetDpiForWindow(ui.hwnd);
    _ = w.DwmSetWindowAttribute(ui.hwnd, w.DWMWA_WINDOW_CORNER_PREFERENCE, &w.DWMWCP_ROUND, 4);
    applyDarkFrame();
    ui.taskbar_created = w.RegisterWindowMessageW(L("TaskbarCreated"));
    poll();
    addTray();
    _ = w.SetTimer(ui.hwnd, timer_poll, 250, null);
    if (std.mem.eql(u8, init.environ_map.get("KASALAUNCHER_OPEN") orelse "", "1")) show();

    var msg: w.MSG = undefined;
    while (w.GetMessageW(&msg, null, 0, 0) > 0) {
        _ = w.TranslateMessage(&msg);
        _ = w.DispatchMessageW(&msg);
    }
}

fn wndProc(hwnd: w.HWND, msg: u32, wp: w.WPARAM, lp: w.LPARAM) callconv(.winapi) w.LRESULT {
    switch (msg) {
        w.WM_PAINT => {
            paint(hwnd);
            return 0;
        },
        w.WM_ERASEBKGND => return 1,
        w.WM_TIMER => {
            poll();
            return 0;
        },
        w.WM_MOUSEMOVE => {
            ui.mouse = pointOf(lp);
            if (!ui.tracking) {
                var t: w.TRACKMOUSEEVENT = .{ .dwFlags = w.TME_LEAVE, .hwndTrack = hwnd };
                _ = w.TrackMouseEvent(&t);
                ui.tracking = true;
            }
            const next = hitAt(ui.mouse);
            if (!sameAction(next, ui.hover)) {
                ui.hover = next;
                _ = w.InvalidateRect(hwnd, null, 0);
            }
            return 0;
        },
        w.WM_MOUSELEAVE => {
            ui.tracking = false;
            ui.mouse = .{ .x = -1, .y = -1 };
            if (ui.hover != null) {
                ui.hover = null;
                _ = w.InvalidateRect(hwnd, null, 0);
            }
            return 0;
        },
        w.WM_SETCURSOR => {
            if (ui.hover) |h| if (h != .row) {
                _ = w.SetCursor(w.LoadCursorW(null, w.IDC_HAND));
                return 1;
            };
        },
        // 누른 자리는 메시지에 실린 좌표로 본다 — 이동 없이 바로 누르는 펜·터치는 직전 이동 기록이 없다.
        w.WM_LBUTTONUP => {
            if (hitAt(pointOf(lp))) |a| act(a);
            return 0;
        },
        w.WM_LBUTTONDBLCLK => {
            if (hitAt(pointOf(lp))) |a| if (a == .row) openApp(a.row);
            return 0;
        },
        w.WM_ACTIVATE => {
            if ((wp & 0xFFFF) == w.WA_INACTIVE and !ui.menu_open) hide();
            return 0;
        },
        w.WM_KEYDOWN => {
            if (wp == 0x1B) hide();
            return 0;
        },
        w.WM_DPICHANGED => {
            ui.dpi = @intCast(wp & 0xFFFF);
            ui.tray_badge = null;
            refreshTray();
            if (w.IsWindowVisible(hwnd) != 0) place();
            return 0;
        },
        w.WM_SETTINGCHANGE => {
            readTheme();
            applyDarkFrame();
            ui.tray_badge = null;
            refreshTray();
            _ = w.InvalidateRect(hwnd, null, 0);
        },
        tray_msg => {
            const event: u32 = @intCast(lp & 0xFFFF);
            switch (event) {
                // 버전 4 면 알림 영역이 왼쪽 클릭마다 WM_LBUTTONUP 뒤에 NIN_SELECT 를 또 보낸다 —
                // 둘 다 받으면 열렸다가 바로 닫힌다. WM_LBUTTONUP 은 버전 4 를 못 받은 옛 알림 영역 몫.
                w.NIN_SELECT, w.NIN_KEYSELECT => toggle(),
                w.WM_LBUTTONUP => if (!ui.tray_v4) toggle(),
                w.WM_CONTEXTMENU => trayMenu(),
                else => {},
            }
            return 0;
        },
        show_msg => {
            show();
            return 0;
        },
        w.WM_DESTROY => {
            removeTray();
            w.PostQuitMessage(0);
            return 0;
        },
        else => if (msg == ui.taskbar_created and ui.taskbar_created != 0) {
            ui.tray_added = false;
            ui.tray_badge = null;
            addTray();
            return 0;
        },
    }
    return w.DefWindowProcW(hwnd, msg, wp, lp);
}

fn pointOf(lp: w.LPARAM) w.POINT {
    return .{ .x = @as(i16, @truncate(lp)), .y = @as(i16, @truncate(lp >> 16)) };
}

extern "kernel32" fn GetUserDefaultUILanguage() callconv(.winapi) u16;

// --- 상태 ---

fn poll() void {
    const json = ui.eng.stateJson(ui.gpa) catch return;
    if (std.mem.eql(u8, json, ui.raw)) {
        ui.gpa.free(json);
    } else {
        const parsed = std.json.parseFromSlice(StateView, ui.gpa, json, .{ .ignore_unknown_fields = true }) catch {
            ui.gpa.free(json);
            return;
        };
        if (ui.parsed) |p| p.deinit();
        ui.gpa.free(ui.raw);
        ui.parsed = parsed;
        ui.raw = json;
        if (w.IsWindowVisible(ui.hwnd) != 0) place();
        refreshTray();
    }
    const st = ui.state() orelse return;
    if (!st.busy() and st.checked_at_ms > 0 and ui.nowMs() - st.checked_at_ms > 30 * 60 * 1000) ui.eng.requestRefresh();
    const visible = w.IsWindowVisible(ui.hwnd) != 0;
    // 돌고 있는 표시(새로 고침·받기)는 판이 보일 때만 부드럽게 다시 그린다.
    const moving = st.busy() or st.remoteBusy();
    if (visible and moving) _ = w.InvalidateRect(ui.hwnd, null, 0);
    _ = w.SetTimer(ui.hwnd, timer_poll, if (visible and moving) 50 else if (moving or st.waiting()) 250 else 2000, null);
}

fn act(a: Action) void {
    switch (a) {
        .refresh => ui.eng.requestRefresh(),
        .update_all => _ = ui.eng.requestInstallAll(),
        .everywhere => _ = ui.fleet.requestEverywhere(),
        .device_install => |i| if (ui.state()) |st| if (st.fleet) |f| {
            if (i < f.devices.len) ui.fleet.requestRemoteInstall(f.devices[i].device_id, null) catch {};
        },
        .login_google => ui.fleet.requestLogin(.google),
        .login_github => ui.fleet.requestLogin(.github),
        .cancel_login => ui.fleet.cancelLogin(),
        .open_terms => openLegal(if (ui.look.lang == .ko) L("https://kasa.page/terms/") else L("https://kasa.page/en/terms/")),
        .open_privacy => openLegal(if (ui.look.lang == .ko) L("https://kasa.page/privacy/") else L("https://kasa.page/en/privacy/")),
        .install => |i| if (ui.state()) |st| {
            if (i < st.apps.len) ui.eng.requestInstall(st.apps[i].id) catch {};
        },
        .channel => |i| selectChannel(i),
        .row => {},
        .menu => panelMenu(),
        .kasaterm_menu => kasatermMenu(),
    }
    poll();
}

fn openLegal(url: [:0]const u16) void {
    _ = w.ShellExecuteW(ui.hwnd, L("open"), url, null, null, 1);
}

fn openApp(i: usize) void {
    const st = ui.state() orelse return;
    if (i >= st.apps.len) return;
    const path = st.apps[i].path orelse return;
    var buf: [1024]u16 = undefined;
    const n = std.unicode.utf8ToUtf16Le(&buf, path) catch return;
    if (n >= buf.len) return;
    buf[n] = 0;
    // 작업 폴더는 그 앱의 폴더 — 시작 메뉴 바로 가기와 같게. 안 주면 런처의 작업 폴더를 물려받아, 작업 폴더 기준으로 파일을 여는 앱이 엉뚱한 자리를 본다.
    var dir: [1024]u16 = undefined;
    const cut = std.mem.lastIndexOfScalar(u16, buf[0..n], '\\') orelse 0;
    @memcpy(dir[0..cut], buf[0..cut]);
    dir[cut] = 0;
    _ = w.ShellExecuteW(null, L("open"), buf[0..n :0], null, if (cut > 0) dir[0..cut :0] else null, 1);
    hide();
}

// --- 창 ---

fn layoutHeight(st: ?StateView) f32 {
    var y: f32 = 14 + 28 + 12;
    if (st) |v| {
        if (v.updates() > 0 or v.remoteUpdates() > 0) y += 32 + 10;
        if (v.@"error".len > 0) y += 30 + 8;
        const rows: f32 = @floatFromInt(if (v.apps.len == 0) 3 else v.apps.len);
        y += rows * 58 + (rows - 1) * 6;
        if (backgroundIndex() != null) y += strip_h;
        y += devicesHeight(v.fleet);
    } else y += 3 * 58 + 2 * 6;
    return y + 10 + 22 + 12;
}

const signin_card_h = 12 + 51 + 12 + 34 + 6 + 34 + 8 + 28 + 12;

fn devicesHeight(fv: ?FleetView) f32 {
    const f = fv orelse return 0;
    var h: f32 = 14 + 18 + 6;
    if (f.signedIn()) {
        const n: f32 = @floatFromInt(f.others());
        h += if (n == 0) 40 else n * 58 + (n - 1) * 6;
    } else if (f.signingIn()) {
        h += 46;
    } else h += signin_card_h;
    if (f.message.len > 0 and !f.signingIn()) h += 6 + 30;
    return h;
}

fn place() void {
    const width: i32 = @intFromFloat(@round(ui.s(372)));
    const height: i32 = @intFromFloat(@round(ui.s(layoutHeight(ui.state()))));
    var icon: w.RECT = .{};
    const id: w.NOTIFYICONIDENTIFIER = .{ .hWnd = ui.hwnd };
    var have_icon = w.Shell_NotifyIconGetRect(&id, &icon) == 0;
    if (!have_icon) {
        var p: w.POINT = .{};
        _ = w.GetCursorPos(&p);
        icon = .{ .left = p.x, .top = p.y, .right = p.x + 1, .bottom = p.y + 1 };
        have_icon = true;
    }
    var mi: w.MONITORINFO = .{};
    const mon = w.MonitorFromRect(&icon, w.MONITOR_DEFAULTTONEAREST) orelse return;
    _ = w.GetMonitorInfoW(mon, &mi);
    const work = mi.rcWork;
    const gap: i32 = @intFromFloat(ui.s(12));
    const cx = @divTrunc(icon.left + icon.right, 2);
    const x = std.math.clamp(cx - @divTrunc(width, 2), work.left + gap, work.right - width - gap);
    const y = if (icon.top >= @divTrunc(work.top + work.bottom, 2)) work.bottom - height - gap else work.top + gap;
    _ = w.SetWindowPos(ui.hwnd, w.HWND_TOPMOST, x, y, width, height, w.SWP_NOACTIVATE);
    _ = w.InvalidateRect(ui.hwnd, null, 0);
}

fn show() void {
    place();
    _ = w.ShowWindow(ui.hwnd, w.SW_SHOW);
    _ = w.SetForegroundWindow(ui.hwnd);
    const st = ui.state();
    if (st) |v| if (!v.busy() and ui.nowMs() - v.checked_at_ms > 10 * 60 * 1000) ui.eng.requestRefresh();
}

fn hide() void {
    if (w.IsWindowVisible(ui.hwnd) == 0) return;
    _ = w.ShowWindow(ui.hwnd, w.SW_HIDE);
    ui.hidden_at_ms = ui.nowMs();
}

/// 판이 떠 있을 때 아이콘을 누르면 먼저 판이 초점을 잃어 접힌다 — 그 직후의 누름은 다시 열지 않는다.
fn toggle() void {
    if (w.IsWindowVisible(ui.hwnd) != 0) return hide();
    if (ui.nowMs() - ui.hidden_at_ms < 300) return;
    show();
}

fn readTheme() void {
    const key = L("Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize");
    var v: u32 = 1;
    var size: u32 = 4;
    if (w.RegGetValueW(w.HKEY_CURRENT_USER, key, L("AppsUseLightTheme"), w.RRF_RT_REG_DWORD, null, &v, &size) == 0) ui.dark = v == 0;
}

fn applyDarkFrame() void {
    const on: u32 = if (ui.dark) 1 else 0;
    _ = w.DwmSetWindowAttribute(ui.hwnd, w.DWMWA_USE_IMMERSIVE_DARK_MODE, &on, 4);
}

// --- 메뉴 ---

const run_key = L("Software\\Microsoft\\Windows\\CurrentVersion\\Run");

fn startsAtLogin() bool {
    var size: u32 = 0;
    return w.RegGetValueW(w.HKEY_CURRENT_USER, run_key, L("KasaLauncher"), w.RRF_RT_REG_SZ, null, null, &size) == 0;
}

fn setStartAtLogin(on: bool) void {
    if (!on) {
        _ = w.RegDeleteKeyValueW(w.HKEY_CURRENT_USER, run_key, L("KasaLauncher"));
        return;
    }
    var path: [1024]u16 = undefined;
    const n = w.GetModuleFileNameW(null, &path, path.len - 3);
    if (n == 0 or n >= path.len - 3) return;
    var quoted: [1030]u16 = undefined;
    quoted[0] = '"';
    @memcpy(quoted[1 .. n + 1], path[0..n]);
    quoted[n + 1] = '"';
    quoted[n + 2] = 0;
    _ = w.RegSetKeyValueW(w.HKEY_CURRENT_USER, run_key, L("KasaLauncher"), w.REG_SZ, &quoted, @intCast((n + 3) * 2));
}

const MenuEntry = struct { id: usize, text: ?[*:0]const u16, checked: bool = false, dim: bool = false };

fn popupMenu(items: []const MenuEntry) usize {
    const menu = w.CreatePopupMenu() orelse return 0;
    defer _ = w.DestroyMenu(menu);
    for (items) |it| {
        if (it.text) |t| {
            _ = w.AppendMenuW(menu, w.MF_STRING | (if (it.checked) @as(u32, w.MF_CHECKED) else 0) | (if (it.dim) @as(u32, w.MF_GRAYED) else 0), it.id, t);
        } else _ = w.AppendMenuW(menu, w.MF_SEPARATOR, 0, null);
    }
    var p: w.POINT = .{};
    _ = w.GetCursorPos(&p);
    _ = w.SetForegroundWindow(ui.hwnd);
    ui.menu_open = true;
    defer ui.menu_open = false;
    return @intCast(@max(0, w.TrackPopupMenu(menu, w.TPM_RETURNCMD | w.TPM_RIGHTBUTTON, p.x, p.y, 0, ui.hwnd, null)));
}

fn runMenuChoice(choice: usize) void {
    switch (choice) {
        1 => ui.eng.requestRefresh(),
        2 => setStartAtLogin(!startsAtLogin()),
        3 => _ = w.PostMessageW(ui.hwnd, w.WM_DESTROY, 0, 0),
        4 => show(),
        5 => ui.fleet.logout(),
        6 => if (kasatermIndex()) |i| openApp(i),
        7 => quitKasaterm(),
        10 => if (kasatermIndex()) |i| {
            openApp(i);
            ui.eng.openKasatermSettings();
        },
        8 => act(.open_terms),
        9 => act(.open_privacy),
        else => {},
    }
}

/// 카사텀 묶음 — 열기·설정·끝내기. 알림 영역 메뉴에서는 맨 위에 백그라운드 상태 줄이 온다.
const KasatermItems = struct {
    status: [160]u16 = undefined,
    open: [96]u16 = undefined,
    settings: [48]u16 = undefined,
    quit: [96]u16 = undefined,

    fn fill(k: *KasatermItems, items: []MenuEntry, with_status: bool) usize {
        const i = kasatermIndex() orelse return 0;
        const st = ui.state().?;
        const name = st.apps[i].name;
        var label: [160]u8 = undefined;
        var n: usize = 0;
        if (with_status and backgroundIndex() != null) if (wideZ(&k.status, backgroundText(st, &label))) |t| {
            items[n] = .{ .id = 0, .text = t, .dim = true };
            n += 1;
        };
        if (wideZ(&k.open, ui.look.f(&label, "open_app", &.{name}))) |t| {
            items[n] = .{ .id = 6, .text = t };
            n += 1;
        }
        if (wideZ(&k.settings, ui.look.t("settings"))) |t| {
            items[n] = .{ .id = 10, .text = t };
            n += 1;
        }
        if (kasatermRunning()) if (wideZ(&k.quit, ui.look.f(&label, "quit_app", &.{name}))) |t| {
            items[n] = .{ .id = 7, .text = t };
            n += 1;
        };
        return n;
    }
};

fn kasatermMenu() void {
    var items: [4]MenuEntry = undefined;
    var texts: KasatermItems = .{};
    const n = texts.fill(&items, false);
    runMenuChoice(popupMenu(items[0..n]));
}

/// 알림 영역 아이콘의 오른쪽 메뉴(`from_tray`)와 판의 … 메뉴. 알림 영역 메뉴에는 카사텀 묶음이 온다 — 런처가 도는 동안
/// 카사텀은 제 알림 영역 아이콘을 내리고 그 메뉴 일을 여기 맡긴다(카사텀 `tray.rs`). 판에서는 카사텀 줄이 그 일을 한다.
fn launcherMenu(from_tray: bool) void {
    var items: [16]MenuEntry = undefined;
    var n: usize = 0;
    var texts: KasatermItems = .{};
    if (from_tray) {
        items[n] = .{ .id = 4, .text = ui.menu_open_text };
        items[n + 1] = .{ .id = 0, .text = null };
        n += 2;
        const added = texts.fill(items[n..], true);
        n += added;
        if (added > 0) {
            items[n] = .{ .id = 0, .text = null };
            n += 1;
        }
    }
    items[n] = .{ .id = 1, .text = ui.menu_check_text };
    items[n + 1] = .{ .id = 2, .text = ui.menu_login_text, .checked = startsAtLogin() };
    n += 2;
    const signed_in = if (ui.state()) |st| if (st.fleet) |f| f.signedIn() else false else false;
    if (!from_tray and signed_in) {
        items[n] = .{ .id = 0, .text = null };
        items[n + 1] = .{ .id = 5, .text = ui.menu_logout_text };
        n += 2;
    }
    items[n] = .{ .id = 0, .text = null };
    items[n + 1] = .{ .id = 8, .text = ui.menu_terms_text };
    items[n + 2] = .{ .id = 9, .text = ui.menu_privacy_text };
    n += 3;
    items[n] = .{ .id = 0, .text = null };
    items[n + 1] = .{ .id = 3, .text = ui.menu_quit_text };
    n += 2;
    runMenuChoice(popupMenu(items[0..n]));
}

fn panelMenu() void {
    launcherMenu(false);
}

fn trayMenu() void {
    launcherMenu(true);
}

fn wideZ(buf: []u16, s: []const u8) ?[*:0]const u16 {
    const n = std.unicode.utf8ToUtf16Le(buf[0 .. buf.len - 1], s) catch return null;
    buf[n] = 0;
    return buf[0..n :0].ptr;
}

// --- 카사텀 ---

fn kasatermIndex() ?usize {
    const st = ui.state() orelse return null;
    for (st.apps, 0..) |a, i| if (std.mem.eql(u8, a.id, "kasaterm") and a.path != null) return i;
    return null;
}

/// 백그라운드 띠를 달 카사텀 줄 — 앱이 돌거나, 꺼졌어도 셸이 돌 때.
fn backgroundIndex() ?usize {
    const i = kasatermIndex() orelse return null;
    return if (ui.state().?.shells() > 0 or kasatermRunning()) i else null;
}

fn backgroundText(st: StateView, buf: []u8) []const u8 {
    var count_buf: [16]u8 = undefined;
    const count = std.fmt.bufPrint(&count_buf, "{d}", .{st.shells()}) catch "";
    if (st.shells() == 0) return ui.look.t("app_running");
    return ui.look.f(buf, if (kasatermRunning()) "shells_running" else "shells_outlive", &.{count});
}

/// 카사텀의 숨은 창 — 세션 끝과 런처의 끝내기를 받는다(카사텀 `session_end.rs`).
const kasaterm_window = L("kasaterm-session-end");

fn kasatermRunning() bool {
    return w.FindWindowW(kasaterm_window, null) != null;
}

/// 트레이 「종료」와 같은 길 — 도는 일이 있으면 카사텀이 창을 보이고 그 안에서 묻는다. 검증 실행·lite 도 같은 창을 띄우지만
/// 카사텀이 트레이로 숨는 본 앱만 듣는다.
fn quitKasaterm() void {
    const msg = w.RegisterWindowMessageW(L("kasaterm.quit"));
    if (msg == 0) return;
    _ = w.AllowSetForegroundWindow(w.ASFW_ANY);
    var after: ?w.HWND = null;
    while (w.FindWindowExW(null, after, kasaterm_window, null)) |h| {
        _ = w.PostMessageW(h, msg, 0, 0);
        after = h;
    }
}

// --- 알림 영역 아이콘 ---

fn addTray() void {
    var nid: w.NOTIFYICONDATAW = .{ .hWnd = ui.hwnd, .uFlags = w.NIF_MESSAGE | w.NIF_ICON | w.NIF_TIP | w.NIF_SHOWTIP, .uCallbackMessage = tray_msg };
    ui.tray_badge = null;
    nid.hIcon = trayIcon(false);
    setTip(&nid, ui.look.t("name"));
    ui.tray_added = w.Shell_NotifyIconW(w.NIM_ADD, &nid) != 0;
    nid.uVersion = 4;
    ui.tray_v4 = w.Shell_NotifyIconW(w.NIM_SETVERSION, &nid) != 0;
    refreshTray();
}

fn removeTray() void {
    var nid: w.NOTIFYICONDATAW = .{ .hWnd = ui.hwnd };
    _ = w.Shell_NotifyIconW(w.NIM_DELETE, &nid);
}

fn refreshTray() void {
    if (!ui.tray_added) return;
    const st = ui.state();
    const n = if (st) |v| v.updates() else 0;
    const shells = if (st) |v| v.shells() else 0;
    const badge = n > 0;
    const badge_same = ui.tray_badge != null and ui.tray_badge.? == badge;
    if (badge_same and ui.tray_shells == shells) return;
    var nid: w.NOTIFYICONDATAW = .{ .hWnd = ui.hwnd, .uFlags = w.NIF_TIP | w.NIF_SHOWTIP };
    if (!badge_same) {
        nid.uFlags |= w.NIF_ICON;
        nid.hIcon = trayIcon(badge);
    }
    var tip: [64]u8 = undefined;
    var shells_tip: [64]u8 = undefined;
    var both: [130]u8 = undefined;
    var count_buf: [16]u8 = undefined;
    const count = std.fmt.bufPrint(&count_buf, "{d}", .{n}) catch "";
    const first = if (badge) ui.look.f(&tip, "tooltip_updates", &.{ ui.look.t("name"), count }) else ui.look.t("name");
    var shells_buf: [16]u8 = undefined;
    const second = if (shells > 0) if (kasatermIndex()) |i| ui.look.f(&shells_tip, "tooltip_shells", &.{ st.?.apps[i].name, std.fmt.bufPrint(&shells_buf, "{d}", .{shells}) catch "" }) else "" else "";
    setTip(&nid, if (second.len > 0) std.fmt.bufPrint(&both, "{s}\n{s}", .{ first, second }) catch first else first);
    _ = w.Shell_NotifyIconW(w.NIM_MODIFY, &nid);
    ui.tray_badge = badge;
    ui.tray_shells = shells;
}

fn setTip(nid: *w.NOTIFYICONDATAW, tip: []const u8) void {
    const n = std.unicode.utf8ToUtf16Le(nid.szTip[0 .. nid.szTip.len - 1], tip) catch 0;
    nid.szTip[n] = 0;
}

fn trayIcon(badge: bool) ?w.HICON {
    const size = w.GetSystemMetricsForDpi(w.SM_CXSMICON, ui.dpi);
    var bmp: ?*w.GpBitmap = null;
    if (w.GdipCreateBitmapFromScan0(size, size, 0, w.PixelFormat32bppARGB, null, &bmp) != 0) return null;
    defer _ = w.GdipDisposeImage(bmp.?);
    var g: ?*w.GpGraphics = null;
    _ = w.GdipGetImageGraphicsContext(bmp.?, &g);
    defer _ = w.GdipDeleteGraphics(g.?);
    _ = w.GdipSetSmoothingMode(g.?, 4);
    _ = w.GdipSetPixelOffsetMode(g.?, 4);
    _ = w.GdipGraphicsClear(g.?, 0);
    const f: f32 = @floatFromInt(size);
    // 카사텀이 알림 영역에 세우던 그 표 — 강조색 판 위 흰 우산. 카사텀은 런처가 도는 동안 제 아이콘을 내리고 이 우산에 맡긴다
    // (카사텀 `tray.rs`). 판이 있어 밝은·어두운 작업 표시줄에서 다 보인다.
    fillRound(g.?, .{ .x = 0, .y = 0, .w = f, .h = f }, f * 0.25, 0xFF2F6FD4);
    drawUmbrella(g.?, .{ .x = f * 0.15, .y = f * 0.15, .w = f * 0.7, .h = f * 0.7 }, f * 0.07, 0xFFFFFFFF);
    if (badge) {
        const d = f * 0.44;
        fillEllipse(g.?, .{ .x = f - d, .y = 0, .w = d, .h = d }, 0xFFFFFFFF);
        fillEllipse(g.?, .{ .x = f - d + f * 0.06, .y = f * 0.06, .w = d - f * 0.12, .h = d - f * 0.12 }, 0xFFFF5A4E);
    }
    var icon: ?w.HICON = null;
    _ = w.GdipCreateHICONFromBitmap(bmp.?, &icon);
    if (ui.tray_icon) |old| _ = w.DestroyIcon(old);
    ui.tray_icon = icon;
    return icon;
}

// --- 그리기 ---

const Fonts = struct {
    family: *w.GpFontFamily,
    title: *w.GpFont,
    name: *w.GpFont,
    body: *w.GpFont,
    small: *w.GpFont,
    small_bold: *w.GpFont,
    tiny: *w.GpFont,
    badge: *w.GpFont,
    pill: *w.GpFont,
    big: *w.GpFont,

    fn create() ?Fonts {
        var family: ?*w.GpFontFamily = null;
        if (w.GdipCreateFontFamilyFromName(font_face, null, &family) != 0) return null;
        return .{
            .family = family.?,
            .title = font(family.?, 15, 1),
            .name = font(family.?, 13, 1),
            .body = font(family.?, 12, 0),
            .small = font(family.?, 11.5, 0),
            .small_bold = font(family.?, 11.5, 1),
            .tiny = font(family.?, 11, 0),
            .badge = font(family.?, 9, 1),
            .pill = font(family.?, 12, 1),
            .big = font(family.?, 17, 1),
        };
    }
    fn font(family: *w.GpFontFamily, px: f32, style: i32) *w.GpFont {
        var f: ?*w.GpFont = null;
        _ = w.GdipCreateFont(family, ui.s(px), style, 2, &f);
        return f.?;
    }
    fn deinit(f: Fonts) void {
        inline for (.{ f.title, f.name, f.body, f.small, f.small_bold, f.tiny, f.badge, f.pill, f.big }) |x| _ = w.GdipDeleteFont(x);
        _ = w.GdipDeleteFontFamily(f.family);
    }
};

fn paint(hwnd: w.HWND) void {
    var ps: w.PAINTSTRUCT = undefined;
    const hdc = w.BeginPaint(hwnd, &ps) orelse return;
    defer _ = w.EndPaint(hwnd, &ps);
    var rc: w.RECT = .{};
    _ = w.GetClientRect(hwnd, &rc);
    const width = rc.right - rc.left;
    const height = rc.bottom - rc.top;
    if (width <= 0 or height <= 0) return;

    const mem = w.CreateCompatibleDC(hdc) orelse return;
    defer _ = w.DeleteDC(mem);
    const info: w.BITMAPINFO = .{ .bmiHeader = .{ .biWidth = width, .biHeight = -height } };
    var bits: ?*anyopaque = null;
    const bmp = w.CreateDIBSection(hdc, &info, 0, &bits, null, 0) orelse return;
    defer _ = w.DeleteObject(bmp);
    const old = w.SelectObject(mem, bmp);
    defer _ = w.SelectObject(mem, old.?);

    var g_opt: ?*w.GpGraphics = null;
    if (w.GdipCreateFromHDC(mem, &g_opt) != 0) return;
    const g = g_opt.?;
    _ = w.GdipSetSmoothingMode(g, 4);
    _ = w.GdipSetPixelOffsetMode(g, 4);
    _ = w.GdipSetTextRenderingHint(g, 4);
    const fonts = Fonts.create() orelse {
        _ = w.GdipDeleteGraphics(g);
        return;
    };
    defer fonts.deinit();

    drawPanel(g, mem, fonts, @floatFromInt(width));
    _ = w.GdipDeleteGraphics(g);
    _ = w.BitBlt(hdc, 0, 0, width, height, mem, 0, 0, w.SRCCOPY);
}

fn drawPanel(g: *w.GpGraphics, hdc: w.HDC, f: Fonts, width_px: f32) void {
    const p = ui.pal();
    ui.hit_count = 0;
    _ = w.GdipGraphicsClear(g, p.bg);
    const st = ui.state();
    const W = width_px;

    // 머리
    var y = ui.s(14);
    drawMarkTile(g, .{ .x = ui.s(16), .y = y, .w = ui.s(28), .h = ui.s(28) });
    text(g, ui.look.t("name"), f.title, p.text, .{ .x = ui.s(54), .y = y - ui.s(2), .w = W - ui.s(110), .h = ui.s(20) }, .near);
    text(g, summary(st), f.body, p.sub, .{ .x = ui.s(54), .y = y + ui.s(16), .w = W - ui.s(110), .h = ui.s(16) }, .near);
    const refresh: w.RectF = .{ .x = W - ui.s(16 + 26), .y = y + ui.s(1), .w = ui.s(26), .h = ui.s(26) };
    const checking = if (st) |v| v.checking else true;
    if (isHover(.refresh)) fillRound(g, refresh, ui.s(6), p.hairline);
    drawRefreshGlyph(g, refresh, if (checking) p.accent else p.sub);
    addHit(refresh, .refresh);
    y += ui.s(28 + 12);

    if (st) |v| {
        const n = v.updates();
        const remote = v.remoteUpdates();
        if (n > 0 or remote > 0) {
            const r: w.RectF = .{ .x = ui.s(12), .y = y, .w = W - ui.s(24), .h = ui.s(32) };
            const everywhere = remote > 0;
            const action: Action = if (everywhere) .everywhere else .update_all;
            const busy = !everywhere and v.anyBusyApp();
            fillRound(g, .{ .x = r.x, .y = r.y + ui.s(2), .w = r.w, .h = r.h }, ui.s(8), 0x22000000 | (p.accent & 0xFFFFFF));
            fillRound(g, r, ui.s(8), if (isHover(action) and !busy) p.accent_hover else p.accent);
            var label_buf: [64]u8 = undefined;
            const label = if (busy)
                ui.look.t("updating")
            else
                std.fmt.bufPrint(&label_buf, "{s}  ·  {d}", .{ ui.look.t(if (everywhere) "update_everywhere" else "update_all"), n + remote }) catch ui.look.t("update_all");
            text(g, label, f.pill, 0xFFFFFFFF, r, .center);
            if (!busy) addHit(r, action);
            y += ui.s(32 + 10);
        }
        if (v.@"error".len > 0) {
            const r: w.RectF = .{ .x = ui.s(12), .y = y, .w = W - ui.s(24), .h = ui.s(30) };
            fillRound(g, r, ui.s(8), p.warn_soft);
            fillEllipse(g, .{ .x = r.x + ui.s(11), .y = r.y + ui.s(12), .w = ui.s(6), .h = ui.s(6) }, p.warn);
            text(g, v.@"error", f.small, p.warn, .{ .x = r.x + ui.s(24), .y = r.y, .w = r.w - ui.s(30), .h = r.h }, .near_middle);
            y += ui.s(30 + 8);
        }
        if (v.apps.len == 0) {
            for (0..3) |_| {
                placeholderRow(g, .{ .x = ui.s(10), .y = y, .w = W - ui.s(20), .h = ui.s(58) });
                y += ui.s(58 + 6);
            }
        }
        const background = backgroundIndex();
        for (v.apps, 0..) |a, i| {
            const r: w.RectF = .{ .x = ui.s(10), .y = y, .w = W - ui.s(20), .h = ui.s(58) };
            const strip = background == i;
            drawRow(g, hdc, f, a, i, r, if (strip) ui.s(strip_h) else 0);
            y += ui.s(58 + 6);
            if (strip) {
                drawStrip(g, f, v, .{ .x = r.x, .y = r.y + r.h, .w = r.w, .h = ui.s(strip_h) });
                y += ui.s(strip_h);
            }
        }
        y -= ui.s(6);
        if (v.fleet) |fv| y = drawDevices(g, f, fv, y, W);
    } else {
        for (0..3) |_| {
            placeholderRow(g, .{ .x = ui.s(10), .y = y, .w = W - ui.s(20), .h = ui.s(58) });
            y += ui.s(58 + 6);
        }
        y -= ui.s(6);
    }

    // 바닥
    y += ui.s(10);
    var when_buf: [64]u8 = undefined;
    text(g, checkedText(st, &when_buf), f.small, p.sub, .{ .x = ui.s(16), .y = y, .w = W - ui.s(80), .h = ui.s(22) }, .near_middle);
    const menu: w.RectF = .{ .x = W - ui.s(16 + 26), .y = y, .w = ui.s(26), .h = ui.s(22) };
    if (isHover(.menu)) fillRound(g, menu, ui.s(6), p.hairline);
    for (0..3) |k| {
        const dx: f32 = @floatFromInt(k);
        fillEllipse(g, .{ .x = menu.x + ui.s(7 + dx * 5), .y = menu.y + ui.s(9.5), .w = ui.s(3), .h = ui.s(3) }, p.sub);
    }
    addHit(menu, .menu);
}

const strip_h = 28;

/// 카사텀 줄 아래의 백그라운드 상태 — 카사텀을 꺼도 셸은 계속 돈다. 카사텀이 내린 알림 영역 아이콘의 일을 여기서 한다.
fn drawStrip(g: *w.GpGraphics, f: Fonts, st: StateView, r: w.RectF) void {
    const p = ui.pal();
    const x = r.x + ui.s(62);
    line(g, &.{ .{ .x = x, .y = r.y }, .{ .x = r.x + r.w - ui.s(10), .y = r.y } }, ui.s(1), p.hairline);
    fillEllipse(g, .{ .x = x, .y = r.y + (r.h - ui.s(7)) / 2, .w = ui.s(7), .h = ui.s(7) }, p.good);
    var buf: [160]u8 = undefined;
    text(g, backgroundText(st, &buf), f.small, p.text, .{ .x = x + ui.s(14), .y = r.y, .w = r.w - ui.s(62 + 14 + 40), .h = r.h }, .near_middle);
    const menu: w.RectF = .{ .x = r.x + r.w - ui.s(10 + 24), .y = r.y + ui.s(4), .w = ui.s(24), .h = ui.s(20) };
    if (isHover(.kasaterm_menu)) fillRound(g, menu, ui.s(6), p.hairline);
    for (0..3) |k| {
        const dx: f32 = @floatFromInt(k);
        fillEllipse(g, .{ .x = menu.x + ui.s(6 + dx * 5), .y = menu.y + ui.s(8.5), .w = ui.s(3), .h = ui.s(3) }, p.sub);
    }
    addHit(menu, .kasaterm_menu);
}

/// `below` 는 카드가 품는 아래 띠의 높이.
fn drawRow(g: *w.GpGraphics, hdc: w.HDC, f: Fonts, a: AppView, i: usize, r: w.RectF, below: f32) void {
    const p = ui.pal();
    const hovered = isHover(.{ .row = i }) or isHover(.{ .install = i }) or isHover(.{ .channel = i }) or (below > 0 and isHover(.kasaterm_menu));
    const card: w.RectF = .{ .x = r.x, .y = r.y, .w = r.w, .h = r.h + below };
    fillRound(g, card, ui.s(10), if (hovered) p.card_hover else p.card);
    addHit(card, .{ .row = i });

    const icon: w.RectF = .{ .x = r.x + ui.s(10), .y = r.y + ui.s(9), .w = ui.s(40), .h = ui.s(40) };
    // 실어 온 아이콘이 먼저다 — 깔린 실행 파일의 아이콘은 버전마다 달라(옛 MSI 의 우산·모니터) 맥 버전과 얼굴이 어긋났다.
    if (bundledIcon(a.id)) |bmp| {
        _ = w.GdipDrawImageRect(g, bmp, icon.x, icon.y, icon.w, icon.h);
    } else if (!drawAppIcon(g, hdc, a, icon)) drawMonogram(g, f, a, icon);

    const tx = icon.x + icon.w + ui.s(12);
    const tw = r.w - (tx - r.x) - ui.s(if (a.channel != null) 164 else 84);
    const name_w = measure(g, a.name, f.name);
    text(g, a.name, f.name, p.text, .{ .x = tx, .y = r.y + ui.s(9), .w = tw, .h = ui.s(19) }, .near);
    if (a.status == .up_to_date) if (a.installed) |v| {
        text(g, v, f.small, p.sub, .{ .x = tx + name_w + ui.s(4), .y = r.y + ui.s(10.5), .w = @max(0, tw - name_w - ui.s(4)), .h = ui.s(17) }, .near);
    };

    const detail_rect: w.RectF = .{ .x = tx, .y = r.y + ui.s(29), .w = tw, .h = ui.s(17) };
    var buf: [160]u8 = undefined;
    switch (a.phase) {
        .downloading, .queued, .verifying, .installing => {
            text(g, phaseText(a, &buf), f.small, p.accent, detail_rect, .near);
            const bar: w.RectF = .{ .x = tx, .y = r.y + ui.s(48), .w = @min(tw, ui.s(180)), .h = ui.s(3) };
            fillRound(g, bar, bar.h / 2, p.accent_soft);
            if (a.phase == .downloading) if (a.progress) |v| {
                fillRound(g, .{ .x = bar.x, .y = bar.y, .w = @max(bar.h, bar.w * @as(f32, @floatCast(v))), .h = bar.h }, bar.h / 2, p.accent);
            };
            if (a.phase != .downloading or a.progress == null) {
                const t: f32 = @floatFromInt(@mod(ui.nowMs(), 1800));
                const phase = if (t < 900) t / 900 else 2 - t / 900;
                fillRound(g, .{ .x = bar.x + bar.w * 0.7 * phase, .y = bar.y, .w = bar.w * 0.3, .h = bar.h }, bar.h / 2, p.accent);
            }
        },
        .waiting_quit => text(g, ui.look.t("quit_to_swap"), f.small, p.sub, detail_rect, .near),
        .idle => if (a.status == .failed and a.message.len > 0) {
            text(g, a.message, f.small, p.warn, detail_rect, .near);
        } else if (a.message.len > 0) {
            text(g, a.message, f.small, p.sub, detail_rect, .near);
        } else if (a.status == .update_available and a.installed != null and a.latest != null) {
            const from_w = measure(g, a.installed.?, f.small);
            text(g, a.installed.?, f.small, p.sub, detail_rect, .near);
            const ax = tx + from_w + ui.s(5);
            const ay = detail_rect.y + ui.s(8.5);
            line(g, &.{ .{ .x = ax, .y = ay }, .{ .x = ax + ui.s(8), .y = ay } }, ui.s(1.3), p.sub);
            line(g, &.{ .{ .x = ax + ui.s(5), .y = ay - ui.s(3) }, .{ .x = ax + ui.s(8), .y = ay }, .{ .x = ax + ui.s(5), .y = ay + ui.s(3) } }, ui.s(1.3), p.sub);
            text(g, a.latest.?, f.small, p.accent, .{ .x = ax + ui.s(13), .y = detail_rect.y, .w = @max(0, tx + tw - ax - ui.s(13)), .h = detail_rect.h }, .near);
        } else {
            const line_text = if (a.status == .not_installed and a.size > 0)
                std.fmt.bufPrint(&buf, "{s} · {s}", .{ a.tagline, sizeText(a.size, buf[100..]) }) catch a.tagline
            else
                a.tagline;
            text(g, line_text, f.small, p.sub, detail_rect, .near);
        },
    }

    const pill: w.RectF = .{ .x = r.x + r.w - ui.s(10 + 64), .y = r.y + ui.s(16), .w = ui.s(64), .h = ui.s(26) };
    if (a.channel) |selected| {
        const action: Action = .{ .channel = i };
        const button: w.RectF = .{ .x = pill.x - ui.s(80), .y = pill.y, .w = ui.s(74), .h = pill.h };
        const enabled = a.phase != .installing;
        fillRound(g, button, ui.s(6), if (enabled and isHover(action)) p.accent_soft else p.hairline);
        const label: w.RectF = .{ .x = button.x + ui.s(4), .y = button.y, .w = button.w - ui.s(19), .h = button.h };
        text(g, ui.look.t(channelKey(selected)), f.small, p.sub, label, .center);
        const x = button.x + button.w - ui.s(13);
        const y = button.y + ui.s(11);
        line(g, &.{ .{ .x = x, .y = y }, .{ .x = x + ui.s(3), .y = y + ui.s(3) }, .{ .x = x + ui.s(6), .y = y } }, ui.s(1.25), p.sub);
        if (enabled) addHit(button, action);
    }
    switch (a.phase) {
        .downloading, .queued, .verifying, .installing => drawSpinner(g, .{ .x = pill.x + pill.w - ui.s(20), .y = pill.y + ui.s(5), .w = ui.s(16), .h = ui.s(16) }, p.accent),
        else => switch (a.status) {
            .update_available => pillButton(g, f, pill, ui.look.t("update"), true, i),
            .not_installed => pillButton(g, f, pill, ui.look.t("install"), false, i),
            .failed => if (a.latest != null) pillButton(g, f, pill, ui.look.t("retry"), false, i),
            .up_to_date => drawCheck(g, .{ .x = pill.x + pill.w - ui.s(18), .y = pill.y + ui.s(5), .w = ui.s(16), .h = ui.s(16) }, p.good),
            .unreleased => text(g, ui.look.t("coming_soon"), f.small, p.sub, pill, .far_middle),
            .unknown => text(g, ui.look.t("unknown_short"), f.small, p.sub, pill, .far_middle),
            else => {},
        },
    }
}

fn channelKey(selected: catalog.ReleaseChannel) []const u8 {
    return switch (selected) {
        .stable => "channel_stable",
        .preview => "channel_preview",
    };
}

fn selectChannel(i: usize) void {
    const st = ui.state() orelse return;
    if (i >= st.apps.len) return;
    const selected = st.apps[i].channel orelse return;
    var id_buf: [40]u8 = undefined;
    const id = st.apps[i].id;
    if (id.len > id_buf.len) return;
    @memcpy(id_buf[0..id.len], id);
    const id_len = id.len;

    var stable_buf: [32]u16 = undefined;
    var preview_buf: [32]u16 = undefined;
    const stable = wideZ(&stable_buf, ui.look.t("channel_stable")) orelse return;
    const preview = wideZ(&preview_buf, ui.look.t("channel_preview")) orelse return;
    const choice = popupMenu(&.{
        .{ .id = 1, .text = stable, .checked = selected == .stable },
        .{ .id = 2, .text = preview, .checked = selected == .preview },
    });
    const channel: catalog.ReleaseChannel = switch (choice) {
        1 => .stable,
        2 => .preview,
        else => return,
    };
    ui.eng.setChannel(id_buf[0..id_len], channel) catch {};
}

// --- 내 기기 ---

/// 실어 온 앱 아이콘 — 빌드의 `app_icons` 와 같은 목록.
const app_icon_ids = [_][]const u8{ "kasaterm", "kasadesk", "kasalite", "kasa-browser", "kasa-studio", "kasarig" };
const app_icon_pngs = blk: {
    var out: [app_icon_ids.len][]const u8 = undefined;
    for (app_icon_ids, 0..) |id, i| out[i] = @embedFile("app-" ++ id ++ ".png");
    break :blk out;
};

fn bitmapFromPng(png: []const u8) ?*w.GpBitmap {
    const stream = w.SHCreateMemStream(png.ptr, @intCast(png.len)) orelse return null;
    defer _ = stream.vtbl.Release(stream);
    var bmp: ?*w.GpBitmap = null;
    return if (w.GdipCreateBitmapFromStream(stream, &bmp) == 0) bmp else null;
}

fn bundledIcon(id: []const u8) ?*w.GpBitmap {
    for (app_icon_ids, 0..) |known, i| if (std.mem.eql(u8, known, id)) return ui.app_icons[i];
    return null;
}

const logo_pngs = [3][]const u8{ @embedFile("google-48.png"), @embedFile("github-48.png"), @embedFile("github-white-48.png") };

/// 로그인 단추 로고. 각 회사 공식 SVG 에서 구운 PNG(`brand/render-providers.swift`) — GDI+ 는 SVG 를 못 그린다.
fn loadLogos() void {
    for (logo_pngs, &ui.logos) |png, *slot| slot.* = bitmapFromPng(png);
    for (app_icon_pngs, &ui.app_icons) |png, *slot| slot.* = bitmapFromPng(png);
    ui.launcher_icon = bitmapFromPng(@embedFile("launcher-icon-128.png"));
}

fn providerButton(g: *w.GpGraphics, f: Fonts, r: w.RectF, label: []const u8, logo: ?*w.GpBitmap, action: Action) void {
    const p = ui.pal();
    const hover = isHover(action);
    fillRound(g, .{ .x = r.x, .y = r.y + ui.s(1), .w = r.w, .h = r.h }, ui.s(8), if (hover) 0x1A000000 else 0x0D000000);
    fillRound(g, r, ui.s(8), p.button);
    strokeRound(g, r, ui.s(8), ui.s(1), if (hover) (p.text & 0xFFFFFF) | 0x33000000 else p.hairline);
    const label_w = measure(g, label, f.pill);
    const logo_w = ui.s(16);
    const gap = ui.s(9);
    const x0 = r.x + (r.w - (logo_w + gap + label_w)) / 2;
    if (logo) |bmp| _ = w.GdipDrawImageRect(g, bmp, x0, r.y + (r.h - logo_w) / 2, logo_w, logo_w);
    text(g, label, f.pill, p.text, .{ .x = x0 + logo_w + gap, .y = r.y, .w = label_w + ui.s(4), .h = r.h }, .near_middle);
    addHit(r, action);
}

fn accountChip(g: *w.GpGraphics, f: Fonts, name: []const u8, right: f32, y: f32) void {
    const p = ui.pal();
    const name_w = @min(measure(g, name, f.tiny), ui.s(170));
    const d = ui.s(16);
    const x = right - name_w - ui.s(5) - d;
    const circle: w.RectF = .{ .x = x, .y = y + ui.s(1), .w = d, .h = d };
    fillRoundGradient(g, circle, d / 2, p.mark_top, p.mark_bottom);
    const first_len = if (name.len > 0) std.unicode.utf8ByteSequenceLength(name[0]) catch 1 else 0;
    var initial_buf: [8]u8 = undefined;
    const initial = std.ascii.upperString(&initial_buf, name[0..@min(first_len, name.len, initial_buf.len)]);
    text(g, if (initial.len > 0) initial else "K", f.badge, 0xFFFFFFFF, circle, .center);
    text(g, name, f.tiny, p.sub, .{ .x = x + d + ui.s(5), .y = y, .w = name_w + ui.s(2), .h = ui.s(18) }, .near_middle);
}

fn drawDevices(g: *w.GpGraphics, f: Fonts, fv: FleetView, top: f32, W: f32) f32 {
    const p = ui.pal();
    var y = top + ui.s(14);
    text(g, ui.look.t("my_devices"), f.small_bold, p.sub, .{ .x = ui.s(16), .y = y, .w = ui.s(120), .h = ui.s(18) }, .near_middle);
    if (fv.signedIn()) accountChip(g, f, fv.name, W - ui.s(16), y) else text(g, ui.look.t("account"), f.tiny, p.sub, .{ .x = ui.s(140), .y = y, .w = W - ui.s(156), .h = ui.s(18) }, .far_middle);
    y += ui.s(18 + 6);
    const x = ui.s(10);
    const cw = W - ui.s(20);

    if (fv.signedIn()) {
        if (fv.others() == 0) {
            const r: w.RectF = .{ .x = x, .y = y, .w = cw, .h = ui.s(40) };
            fillRound(g, r, ui.s(10), p.card);
            var empty_buf: [200]u8 = undefined;
            text(g, ui.look.f(&empty_buf, "no_other_devices", &.{ui.look.t("name")}), f.small, p.sub, .{ .x = r.x + ui.s(12), .y = r.y, .w = r.w - ui.s(24), .h = r.h }, .near_middle);
            y += ui.s(40);
        } else {
            for (fv.devices, 0..) |d, i| {
                if (d.current) continue;
                drawDeviceRow(g, f, d, i, .{ .x = x, .y = y, .w = cw, .h = ui.s(58) });
                y += ui.s(58 + 6);
            }
            y -= ui.s(6);
        }
    } else if (fv.signingIn()) {
        const r: w.RectF = .{ .x = x, .y = y, .w = cw, .h = ui.s(46) };
        fillRound(g, r, ui.s(10), p.card);
        drawSpinner(g, .{ .x = r.x + ui.s(13), .y = r.y + ui.s(15), .w = ui.s(16), .h = ui.s(16) }, p.accent);
        text(g, ui.look.t("signing_in"), f.body, p.text, .{ .x = r.x + ui.s(38), .y = r.y, .w = r.w - ui.s(120), .h = r.h }, .near_middle);
        textButton(g, f, .{ .x = r.x + r.w - ui.s(10 + 64), .y = r.y + ui.s(10), .w = ui.s(64), .h = ui.s(26) }, ui.look.t("cancel"), .cancel_login);
        y += ui.s(46);
    } else {
        const r: w.RectF = .{ .x = x, .y = y, .w = cw, .h = ui.s(signin_card_h) };
        fillRound(g, r, ui.s(10), p.card);
        drawMarkTile(g, .{ .x = r.x + ui.s(12), .y = r.y + ui.s(12), .w = ui.s(30), .h = ui.s(30) });
        const tx = r.x + ui.s(53);
        const tw = r.w - ui.s(53 + 12);
        text(g, ui.look.t("signin_title"), f.name, p.text, .{ .x = tx, .y = r.y + ui.s(11), .w = tw, .h = ui.s(19) }, .near);
        textWrapped(g, ui.look.t("signin_body"), f.small, p.sub, .{ .x = tx, .y = r.y + ui.s(31), .w = tw, .h = ui.s(34) });
        const by = r.y + ui.s(12 + 51 + 12);
        const dark_logo = if (ui.dark) ui.logos[2] else ui.logos[1];
        providerButton(g, f, .{ .x = r.x + ui.s(12), .y = by, .w = r.w - ui.s(24), .h = ui.s(34) }, ui.look.t("signin_google"), ui.logos[0], .login_google);
        providerButton(g, f, .{ .x = r.x + ui.s(12), .y = by + ui.s(40), .w = r.w - ui.s(24), .h = ui.s(34) }, ui.look.t("signin_github"), dark_logo, .login_github);
        const link_x = r.x + ui.s(12);
        const link_y = by + ui.s(82);
        const link_w = (r.w - ui.s(32)) / 2;
        textButton(g, f, .{ .x = link_x, .y = link_y, .w = link_w, .h = ui.s(28) }, ui.look.t("terms_of_service"), .open_terms);
        textButton(g, f, .{ .x = link_x + link_w + ui.s(8), .y = link_y, .w = link_w, .h = ui.s(28) }, ui.look.t("privacy_policy"), .open_privacy);
        y += r.h;
    }

    if (fv.message.len > 0 and !fv.signingIn()) {
        y += ui.s(6);
        const r: w.RectF = .{ .x = ui.s(12), .y = y, .w = W - ui.s(24), .h = ui.s(30) };
        fillRound(g, r, ui.s(8), p.warn_soft);
        fillEllipse(g, .{ .x = r.x + ui.s(11), .y = r.y + ui.s(12), .w = ui.s(6), .h = ui.s(6) }, p.warn);
        text(g, fv.message, f.small, p.warn, .{ .x = r.x + ui.s(24), .y = r.y, .w = r.w - ui.s(30), .h = r.h }, .near_middle);
        y += ui.s(30);
    }
    return y;
}

fn drawDeviceRow(g: *w.GpGraphics, f: Fonts, d: DeviceView, i: usize, r: w.RectF) void {
    const p = ui.pal();
    fillRound(g, r, ui.s(10), if (isHover(.{ .device_install = i })) p.card_hover else p.card);

    const tile: w.RectF = .{ .x = r.x + ui.s(13), .y = r.y + ui.s(12), .w = ui.s(34), .h = ui.s(34) };
    fillRound(g, tile, ui.s(9), p.accent_soft);
    drawDeviceGlyph(g, tile, std.mem.eql(u8, d.os, "windows"), p.accent);
    fillEllipse(g, .{ .x = tile.x + tile.w - ui.s(5), .y = tile.y + tile.h - ui.s(5), .w = ui.s(9), .h = ui.s(9) }, p.card);
    fillEllipse(g, .{ .x = tile.x + tile.w - ui.s(4), .y = tile.y + tile.h - ui.s(4), .w = ui.s(7), .h = ui.s(7) }, if (d.online) p.good else (p.sub & 0xFFFFFF) | 0x80000000);

    const tx = r.x + ui.s(62);
    const tw = r.w - ui.s(62) - ui.s(84);
    text(g, d.name, f.name, if (d.online) p.text else p.sub, .{ .x = tx, .y = r.y + ui.s(9), .w = tw, .h = ui.s(19) }, .near);
    const detail: w.RectF = .{ .x = tx, .y = r.y + ui.s(29), .w = tw, .h = ui.s(17) };
    var buf: [200]u8 = undefined;
    if (d.working()) |a| {
        text(g, remotePhaseText(a, &buf), f.small, p.accent, detail, .near);
        const bar: w.RectF = .{ .x = tx, .y = r.y + ui.s(48), .w = @min(tw, ui.s(180)), .h = ui.s(3) };
        fillRound(g, bar, bar.h / 2, p.accent_soft);
        if (std.mem.eql(u8, a.phase, "downloading") and a.progress > 0) {
            fillRound(g, .{ .x = bar.x, .y = bar.y, .w = @max(bar.h, bar.w * @as(f32, @floatCast(a.progress))), .h = bar.h }, bar.h / 2, p.accent);
        } else {
            const t: f32 = @floatFromInt(@mod(ui.nowMs(), 1800));
            const phase = if (t < 900) t / 900 else 2 - t / 900;
            fillRound(g, .{ .x = bar.x + bar.w * 0.7 * phase, .y = bar.y, .w = bar.w * 0.3, .h = bar.h }, bar.h / 2, p.accent);
        }
    } else {
        var warn = false;
        const line_text = deviceSummary(d, &buf, &warn);
        text(g, line_text, f.small, if (warn) p.warn else p.sub, detail, .near);
    }

    const pill: w.RectF = .{ .x = r.x + r.w - ui.s(10 + 64), .y = r.y + ui.s(16), .w = ui.s(64), .h = ui.s(26) };
    if (!d.online) {
        text(g, ui.look.t("offline"), f.small, p.sub, pill, .far_middle);
    } else if (d.working() != null) {
        drawSpinner(g, .{ .x = pill.x + pill.w - ui.s(20), .y = pill.y + ui.s(5), .w = ui.s(16), .h = ui.s(16) }, p.accent);
    } else if (d.updates() > 0) {
        const hover = isHover(.{ .device_install = i });
        fillRound(g, pill, ui.s(6), if (hover) p.accent_hover else p.accent);
        text(g, ui.look.t("update"), f.pill, 0xFFFFFFFF, pill, .center);
        addHit(pill, .{ .device_install = i });
    } else if (hasInstalled(d)) {
        drawCheck(g, .{ .x = pill.x + pill.w - ui.s(18), .y = pill.y + ui.s(5), .w = ui.s(16), .h = ui.s(16) }, p.good);
    }
}

fn hasInstalled(d: DeviceView) bool {
    for (d.apps) |a| if (a.installed != null) return true;
    return false;
}

fn deviceSummary(d: DeviceView, buf: []u8, warn: *bool) []const u8 {
    for (d.apps) |a| if (std.mem.eql(u8, a.phase, "waiting_quit"))
        return ui.look.f(buf, "quit_app_to_swap", &.{localName(a)});
    for (d.apps) |a| if (std.mem.eql(u8, a.status, "failed") and a.message.len > 0) {
        warn.* = true;
        return std.fmt.bufPrint(buf, "{s}: {s}", .{ localName(a), a.message }) catch a.message;
    };
    const n = d.updates();
    if (n > 0) {
        var names: [120]u8 = undefined;
        var len: usize = 0;
        for (d.apps) |a| if (a.waitsForUpdate()) {
            const sep: []const u8 = if (len > 0) ", " else "";
            const nm = localName(a);
            if (len + sep.len + nm.len > names.len) break;
            @memcpy(names[len..][0..sep.len], sep);
            len += sep.len;
            @memcpy(names[len..][0..nm.len], nm);
            len += nm.len;
        };
        var count_buf: [16]u8 = undefined;
        const count = std.fmt.bufPrint(&count_buf, "{d}", .{n}) catch "";
        return if (d.online)
            ui.look.f(buf, "device_updates", &.{ count, names[0..len] })
        else
            ui.look.f(buf, "device_updates_offline", &.{names[0..len]});
    }
    if (!d.online) return ui.look.t("offline");
    return ui.look.t(if (hasInstalled(d)) "all_up_to_date" else "no_kasa_apps");
}

fn remotePhaseText(a: RemoteApp, buf: []u8) []const u8 {
    var pct_buf: [80]u8 = undefined;
    var num_buf: [8]u8 = undefined;
    const what: []const u8 = if (std.mem.eql(u8, a.phase, "queued"))
        ui.look.t("queued")
    else if (std.mem.eql(u8, a.phase, "verifying"))
        ui.look.t("verifying")
    else if (std.mem.eql(u8, a.phase, "installing"))
        ui.look.t("installing")
    else if (std.mem.eql(u8, a.phase, "downloading") and a.progress > 0)
        ui.look.f(&pct_buf, "downloading_pct", &.{std.fmt.bufPrint(&num_buf, "{d}", .{@as(u32, @intFromFloat(a.progress * 100))}) catch ""})
    else
        ui.look.t("downloading");
    return ui.look.f(buf, "remote_phase", &.{ localName(a), what });
}

/// 다른 기기는 제 언어로 앱 이름을 올린다 — 이 화면의 말로 바꿔 보여 준다.
fn localName(a: RemoteApp) []const u8 {
    if (ui.state()) |st| for (st.apps) |mine| if (std.mem.eql(u8, mine.id, a.id)) return mine.name;
    return a.name;
}

/// 맥은 노트북, Windows 는 모니터 — 선 몇 개로 그린다.
fn drawDeviceGlyph(g: *w.GpGraphics, r: w.RectF, monitor: bool, color: u32) void {
    const cx = r.x + r.w / 2;
    const sw = ui.s(1.6);
    if (monitor) {
        strokeRound(g, .{ .x = cx - ui.s(8), .y = r.y + ui.s(9), .w = ui.s(16), .h = ui.s(11) }, ui.s(1.5), sw, color);
        line(g, &.{ .{ .x = cx, .y = r.y + ui.s(20) }, .{ .x = cx, .y = r.y + ui.s(24) } }, sw, color);
        line(g, &.{ .{ .x = cx - ui.s(4), .y = r.y + ui.s(24.5) }, .{ .x = cx + ui.s(4), .y = r.y + ui.s(24.5) } }, sw, color);
    } else {
        strokeRound(g, .{ .x = cx - ui.s(7), .y = r.y + ui.s(10), .w = ui.s(14), .h = ui.s(10) }, ui.s(1.5), sw, color);
        line(g, &.{ .{ .x = cx - ui.s(10), .y = r.y + ui.s(23) }, .{ .x = cx + ui.s(10), .y = r.y + ui.s(23) } }, sw, color);
    }
}

fn strokeRound(g: *w.GpGraphics, r: w.RectF, radius: f32, width: f32, color: u32) void {
    const path = roundPath(r, radius) orelse return;
    defer _ = w.GdipDeletePath(path);
    var pen: ?*w.GpPen = null;
    _ = w.GdipCreatePen1(color, width, 2, &pen);
    defer _ = w.GdipDeletePen(pen.?);
    _ = w.GdipDrawPath(g, pen.?, path);
}

fn textButton(g: *w.GpGraphics, f: Fonts, r: w.RectF, label: []const u8, action: Action) void {
    const p = ui.pal();
    fillRound(g, r, ui.s(6), if (isHover(action)) (p.accent_soft & 0xFFFFFF) | 0x33000000 else p.accent_soft);
    text(g, label, f.pill, p.accent, r, .center);
    addHit(r, action);
}

fn pillButton(g: *w.GpGraphics, f: Fonts, r: w.RectF, label: []const u8, filled: bool, i: usize) void {
    const p = ui.pal();
    const hover = isHover(.{ .install = i });
    if (filled) {
        fillRound(g, r, ui.s(6), if (hover) p.accent_hover else p.accent);
        text(g, label, f.pill, 0xFFFFFFFF, r, .center);
    } else {
        fillRound(g, r, ui.s(6), if (hover) (p.accent_soft & 0xFFFFFF) | 0x33000000 else p.accent_soft);
        text(g, label, f.pill, p.accent, r, .center);
    }
    addHit(r, .{ .install = i });
}

fn placeholderRow(g: *w.GpGraphics, r: w.RectF) void {
    const p = ui.pal();
    fillRound(g, r, ui.s(10), p.card);
    fillRound(g, .{ .x = r.x + ui.s(13), .y = r.y + ui.s(12), .w = ui.s(34), .h = ui.s(34) }, ui.s(9), p.hairline);
    fillRound(g, .{ .x = r.x + ui.s(62), .y = r.y + ui.s(17), .w = ui.s(90), .h = ui.s(9) }, ui.s(4.5), p.hairline);
    fillRound(g, .{ .x = r.x + ui.s(62), .y = r.y + ui.s(33), .w = ui.s(150), .h = ui.s(7) }, ui.s(3.5), p.hairline);
}

fn summary(st: ?StateView) []const u8 {
    const v = st orelse return ui.look.t("checking_apps");
    if (v.checking) {
        var seen = false;
        for (v.apps) |a| if (a.status != .checking) {
            seen = true;
        };
        if (!seen) return ui.look.t("checking_apps");
    }
    const n = v.updates();
    const remote = v.remoteUpdates();
    const S = struct {
        var buf: [96]u8 = undefined;
        var a: [16]u8 = undefined;
        var b: [16]u8 = undefined;
    };
    const ns = std.fmt.bufPrint(&S.a, "{d}", .{n}) catch "";
    const rs = std.fmt.bufPrint(&S.b, "{d}", .{remote}) catch "";
    if (n > 0 and remote > 0) return ui.look.f(&S.buf, "summary_both", &.{ ns, rs });
    if (remote > 0) return ui.look.f(&S.buf, "summary_remote", &.{rs});
    if (n > 0) return ui.look.f(&S.buf, "summary_local", &.{ns});
    if (v.anyUnknown()) return ui.look.t("summary_unknown");
    for (v.apps) |a| if (a.installed != null) return ui.look.t("all_up_to_date");
    return ui.look.t("summary_pick");
}

fn checkedText(st: ?StateView, buf: []u8) []const u8 {
    const v = st orelse return "";
    if (v.checking) return ui.look.t("checking");
    if (v.checked_at_ms <= 0) return "";
    const ago = @divTrunc(ui.nowMs() - v.checked_at_ms, 1000);
    if (ago < 60) return ui.look.t("checked_now");
    var num: [16]u8 = undefined;
    if (ago < 3600) return ui.look.f(buf, "checked_minutes", &.{std.fmt.bufPrint(&num, "{d}", .{@divTrunc(ago, 60)}) catch ""});
    return ui.look.f(buf, "checked_hours", &.{std.fmt.bufPrint(&num, "{d}", .{@divTrunc(ago, 3600)}) catch ""});
}

fn phaseText(a: AppView, buf: []u8) []const u8 {
    return switch (a.phase) {
        .queued => ui.look.t("queued"),
        .verifying => ui.look.t("verifying"),
        .installing => ui.look.t("installing_admin"),
        .downloading => if (a.progress) |p| blk: {
            var done_buf: [24]u8 = undefined;
            var total_buf: [24]u8 = undefined;
            var pct_buf: [8]u8 = undefined;
            const done: u64 = @intFromFloat(@as(f64, @floatFromInt(a.size)) * p);
            const pct = std.fmt.bufPrint(&pct_buf, "{d}", .{@as(u32, @intFromFloat(p * 100))}) catch "";
            break :blk ui.look.f(buf, "downloading_progress", &.{ pct, sizeText(done, &done_buf), sizeText(a.size, &total_buf) });
        } else ui.look.t("downloading"),
        else => "",
    };
}

fn sizeText(bytes: u64, buf: []u8) []const u8 {
    const b: f64 = @floatFromInt(bytes);
    if (b >= 1e6) return std.fmt.bufPrint(buf, "{d:.1} MB", .{b / 1e6}) catch "";
    return std.fmt.bufPrint(buf, "{d} KB", .{@as(u64, @intFromFloat(b / 1e3))}) catch "";
}

// --- 맞히기 ---

fn addHit(r: w.RectF, a: Action) void {
    if (ui.hit_count == ui.hits.len) return;
    ui.hits[ui.hit_count] = .{ .rect = r, .action = a };
    ui.hit_count += 1;
}

/// 나중에 그린 것이 위다 — 줄 위의 단추가 줄보다 먼저 맞는다.
fn hitAt(pt: w.POINT) ?Action {
    const x: f32 = @floatFromInt(pt.x);
    const y: f32 = @floatFromInt(pt.y);
    var i = ui.hit_count;
    while (i > 0) {
        i -= 1;
        const r = ui.hits[i].rect;
        if (x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h) return ui.hits[i].action;
    }
    return null;
}

fn isHover(a: Action) bool {
    return sameAction(ui.hover, a);
}

fn sameAction(a: ?Action, b: ?Action) bool {
    if (a == null or b == null) return a == null and b == null;
    return switch (a.?) {
        .install => |i| b.? == .install and b.?.install == i,
        .channel => |i| b.? == .channel and b.?.channel == i,
        .device_install => |i| b.? == .device_install and b.?.device_install == i,
        .row => |i| b.? == .row and b.?.row == i,
        else => std.meta.activeTag(a.?) == std.meta.activeTag(b.?),
    };
}

// --- 그림 조각 ---

/// 카사런처의 표식 — Lucide 우산(카사텀이 쓰던 것). 맥 `Mark.umbrella` 와 같은 선을 24 단위에서 r 에 맞춘다:
/// 덮개(닫힌 선), 자루와 고리, 꼭지.
fn drawUmbrella(g: *w.GpGraphics, r: w.RectF, width: f32, color: u32) void {
    const s = @min(r.w, r.h) / 24;
    const o: w.PointF = .{ .x = r.x + r.w / 2 - 12 * s, .y = r.y + r.h / 2 - 12 * s };
    var canopy: [28]w.PointF = undefined;
    arcPoints(canopy[0..25], o, s, 12, 14.287, 10.284, 194.42, 345.58);
    canopy[25] = .{ .x = o.x + 21 * s, .y = o.y + 13 * s };
    canopy[26] = .{ .x = o.x + 3 * s, .y = o.y + 13 * s };
    canopy[27] = canopy[0];
    line(g, &canopy, width, color);
    var handle: [10]w.PointF = undefined;
    handle[0] = .{ .x = o.x + 12 * s, .y = o.y + 13 * s };
    arcPoints(handle[1..], o, s, 14, 20, 2, 180, 0);
    line(g, &handle, width, color);
    line(g, &.{ .{ .x = o.x + 12 * s, .y = o.y + 2 * s }, .{ .x = o.x + 12 * s, .y = o.y + 4 * s } }, width, color);
}

/// (cx, cy) 반지름 radius 의 호를 from°→to° 로 고르게 나눈 점들(아래가 +y, 각도는 시계 방향).
fn arcPoints(out: []w.PointF, o: w.PointF, s: f32, cx: f32, cy: f32, radius: f32, from: f32, to: f32) void {
    const n: f32 = @floatFromInt(out.len - 1);
    for (out, 0..) |*p, i| {
        const t = (from + (to - from) * @as(f32, @floatFromInt(i)) / n) * std.math.pi / 180;
        p.* = .{ .x = o.x + (cx + radius * @cos(t)) * s, .y = o.y + (cy + radius * @sin(t)) * s };
    }
}

fn drawMarkTile(g: *w.GpGraphics, r: w.RectF) void {
    if (ui.launcher_icon) |bmp| {
        _ = w.GdipDrawImageRect(g, bmp, r.x, r.y, r.w, r.h);
        return;
    }
    const p = ui.pal();
    fillRound(g, .{ .x = r.x, .y = r.y + ui.s(1.5), .w = r.w, .h = r.h }, r.w * 0.28, 0x40000000 | (p.mark_bottom & 0xFFFFFF));
    fillRoundGradient(g, r, r.w * 0.28, p.mark_top, p.mark_bottom);
    drawUmbrella(g, .{ .x = r.x + r.w * 0.2, .y = r.y + r.h * 0.2, .w = r.w * 0.6, .h = r.h * 0.6 }, r.w * 0.07, 0xFFFFFFFF);
}

fn drawMonogram(g: *w.GpGraphics, f: Fonts, a: AppView, r: w.RectF) void {
    const colors: [2]u32 = if (std.mem.eql(u8, a.id, "kasaterm"))
        .{ 0xFF3D7FE6, 0xFF2353B0 }
    else if (std.mem.eql(u8, a.id, "kasadesk"))
        .{ 0xFF2FB3A3, 0xFF1D7F86 }
    else if (std.mem.eql(u8, a.id, "kasalite"))
        .{ 0xFF7C8DA8, 0xFF4D5D78 }
    else if (std.mem.eql(u8, a.id, "kasa-studio"))
        .{ 0xFFE07AA5, 0xFFA94B86 }
    else if (std.mem.eql(u8, a.id, "kasa-browser"))
        .{ 0xFFF0A04B, 0xFFC4672A }
    else if (std.mem.eql(u8, a.id, "kasarig"))
        .{ 0xFFC85A7E, 0xFF8E3459 }
    else
        .{ 0xFF8A7CE0, 0xFF5A4DB0 };
    const inset = r.w * 0.08;
    const tile: w.RectF = .{ .x = r.x + inset, .y = r.y + inset, .w = r.w - 2 * inset, .h = r.h - 2 * inset };
    const alpha: u32 = if (a.status == .unreleased) 0x8C000000 else 0xFF000000;
    fillRoundGradient(g, tile, tile.w * 0.26, alpha | (colors[0] & 0xFFFFFF), alpha | (colors[1] & 0xFFFFFF));
    const first_len = std.unicode.utf8ByteSequenceLength(a.name[0]) catch 1;
    text(g, a.name[0..@min(first_len, a.name.len)], f.big, 0xFFFFFFFF, tile, .center);
}

fn drawAppIcon(g: *w.GpGraphics, hdc: w.HDC, a: AppView, r: w.RectF) bool {
    const path = a.path orelse return false;
    const icon = iconFor(path, @intFromFloat(r.w)) orelse return false;
    _ = w.GdipFlush(g, 1);
    return w.DrawIconEx(hdc, @intFromFloat(r.x), @intFromFloat(r.y), icon, @intFromFloat(r.w), @intFromFloat(r.h), 0, null, w.DI_NORMAL) != 0;
}

fn iconFor(path: []const u8, size: i32) ?w.HICON {
    if (ui.icons.get(path)) |hit| return hit;
    var buf: [1024]u16 = undefined;
    const n = std.unicode.utf8ToUtf16Le(&buf, path) catch return null;
    if (n >= buf.len) return null;
    buf[n] = 0;
    var icon: ?w.HICON = null;
    const got = w.PrivateExtractIconsW(buf[0..n :0], 0, size, size, &icon, null, 1, 0);
    const value: ?w.HICON = if (got == 1 and got != 0xFFFFFFFF) icon else null;
    const key = ui.gpa.dupe(u8, path) catch return value;
    ui.icons.put(ui.gpa, key, value) catch {};
    return value;
}

fn drawRefreshGlyph(g: *w.GpGraphics, r: w.RectF, color: u32) void {
    var path: ?*w.GpPath = null;
    _ = w.GdipCreatePath(0, &path);
    defer _ = w.GdipDeletePath(path.?);
    const c = ui.s(6.5);
    const cx = r.x + r.w / 2;
    const cy = r.y + r.h / 2;
    const spin: f32 = if (ui.state()) |v| (if (v.checking) @floatFromInt(@mod(@divTrunc(ui.nowMs(), 4), 360)) else 0) else 0;
    _ = w.GdipAddPathArc(path.?, cx - c, cy - c, 2 * c, 2 * c, -60 + spin, 290);
    var pen: ?*w.GpPen = null;
    _ = w.GdipCreatePen1(color, ui.s(1.6), 2, &pen);
    defer _ = w.GdipDeletePen(pen.?);
    _ = w.GdipSetPenStartCap(pen.?, 2);
    _ = w.GdipSetPenEndCap(pen.?, 2);
    _ = w.GdipDrawPath(g, pen.?, path.?);
    const ang = std.math.degreesToRadians(-60 + spin);
    const ex = cx + c * @cos(ang);
    const ey = cy + c * @sin(ang);
    line(g, &.{ .{ .x = ex - ui.s(3.2), .y = ey - ui.s(1.2) }, .{ .x = ex, .y = ey }, .{ .x = ex + ui.s(0.6), .y = ey - ui.s(3.4) } }, ui.s(1.6), color);
}

fn drawCheck(g: *w.GpGraphics, r: w.RectF, color: u32) void {
    fillEllipse(g, r, color);
    line(g, &.{ .{ .x = r.x + r.w * 0.28, .y = r.y + r.h * 0.52 }, .{ .x = r.x + r.w * 0.44, .y = r.y + r.h * 0.68 }, .{ .x = r.x + r.w * 0.73, .y = r.y + r.h * 0.36 } }, r.w * 0.12, 0xFFFFFFFF);
}

fn drawSpinner(g: *w.GpGraphics, r: w.RectF, color: u32) void {
    var path: ?*w.GpPath = null;
    _ = w.GdipCreatePath(0, &path);
    defer _ = w.GdipDeletePath(path.?);
    const spin: f32 = @floatFromInt(@mod(@divTrunc(ui.nowMs(), 3), 360));
    _ = w.GdipAddPathArc(path.?, r.x + 1, r.y + 1, r.w - 2, r.h - 2, spin, 270);
    var pen: ?*w.GpPen = null;
    _ = w.GdipCreatePen1(color, ui.s(1.8), 2, &pen);
    defer _ = w.GdipDeletePen(pen.?);
    _ = w.GdipSetPenStartCap(pen.?, 2);
    _ = w.GdipSetPenEndCap(pen.?, 2);
    _ = w.GdipDrawPath(g, pen.?, path.?);
}

fn roundPath(r: w.RectF, radius: f32) ?*w.GpPath {
    var path: ?*w.GpPath = null;
    if (w.GdipCreatePath(0, &path) != 0) return null;
    const d = @min(radius * 2, @min(r.w, r.h));
    _ = w.GdipAddPathArc(path.?, r.x, r.y, d, d, 180, 90);
    _ = w.GdipAddPathArc(path.?, r.x + r.w - d, r.y, d, d, 270, 90);
    _ = w.GdipAddPathArc(path.?, r.x + r.w - d, r.y + r.h - d, d, d, 0, 90);
    _ = w.GdipAddPathArc(path.?, r.x, r.y + r.h - d, d, d, 90, 90);
    _ = w.GdipClosePathFigure(path.?);
    return path;
}

fn fillRound(g: *w.GpGraphics, r: w.RectF, radius: f32, color: u32) void {
    const path = roundPath(r, radius) orelse return;
    defer _ = w.GdipDeletePath(path);
    var brush: ?*w.GpBrush = null;
    _ = w.GdipCreateSolidFill(color, &brush);
    defer _ = w.GdipDeleteBrush(brush.?);
    _ = w.GdipFillPath(g, brush.?, path);
}

fn fillRoundGradient(g: *w.GpGraphics, r: w.RectF, radius: f32, top: u32, bottom: u32) void {
    const path = roundPath(r, radius) orelse return;
    defer _ = w.GdipDeletePath(path);
    var brush: ?*w.GpBrush = null;
    _ = w.GdipCreateLineBrush(&.{ .x = r.x, .y = r.y - 1 }, &.{ .x = r.x + r.w, .y = r.y + r.h + 1 }, top, bottom, 0, &brush);
    defer _ = w.GdipDeleteBrush(brush.?);
    _ = w.GdipFillPath(g, brush.?, path);
}

fn fillEllipse(g: *w.GpGraphics, r: w.RectF, color: u32) void {
    var brush: ?*w.GpBrush = null;
    _ = w.GdipCreateSolidFill(color, &brush);
    defer _ = w.GdipDeleteBrush(brush.?);
    _ = w.GdipFillEllipse(g, brush.?, r.x, r.y, r.w, r.h);
}

fn line(g: *w.GpGraphics, pts: []const w.PointF, width: f32, color: u32) void {
    var pen: ?*w.GpPen = null;
    _ = w.GdipCreatePen1(color, width, 2, &pen);
    defer _ = w.GdipDeletePen(pen.?);
    _ = w.GdipSetPenStartCap(pen.?, 2);
    _ = w.GdipSetPenEndCap(pen.?, 2);
    _ = w.GdipSetPenLineJoin(pen.?, 2);
    _ = w.GdipDrawLines(g, pen.?, pts.ptr, @intCast(pts.len));
}

const Align = enum { near, center, near_middle, far_middle };

fn text(g: *w.GpGraphics, s: []const u8, font: *w.GpFont, color: u32, r: w.RectF, al: Align) void {
    var buf: [512]u16 = undefined;
    const n = std.unicode.utf8ToUtf16Le(&buf, s) catch return;
    var fmt: ?*w.GpStringFormat = null;
    _ = w.GdipCreateStringFormat(0x1000, 0, &fmt);
    defer _ = w.GdipDeleteStringFormat(fmt.?);
    _ = w.GdipSetStringFormatTrimming(fmt.?, 3);
    const h: i32 = switch (al) {
        .near, .near_middle => 0,
        .center => 1,
        .far_middle => 2,
    };
    const v: i32 = switch (al) {
        .near => 0,
        else => 1,
    };
    _ = w.GdipSetStringFormatAlign(fmt.?, h);
    _ = w.GdipSetStringFormatLineAlign(fmt.?, v);
    var brush: ?*w.GpBrush = null;
    _ = w.GdipCreateSolidFill(color, &brush);
    defer _ = w.GdipDeleteBrush(brush.?);
    _ = w.GdipDrawString(g, &buf, @intCast(n), font, &r, fmt.?, brush.?);
}

/// 줄을 넘기는 글 — 카드 설명처럼 두 줄까지 가는 곳.
fn textWrapped(g: *w.GpGraphics, s: []const u8, font: *w.GpFont, color: u32, r: w.RectF) void {
    var buf: [512]u16 = undefined;
    const n = std.unicode.utf8ToUtf16Le(&buf, s) catch return;
    var fmt: ?*w.GpStringFormat = null;
    _ = w.GdipCreateStringFormat(0, 0, &fmt);
    defer _ = w.GdipDeleteStringFormat(fmt.?);
    _ = w.GdipSetStringFormatTrimming(fmt.?, 3);
    var brush: ?*w.GpBrush = null;
    _ = w.GdipCreateSolidFill(color, &brush);
    defer _ = w.GdipDeleteBrush(brush.?);
    _ = w.GdipDrawString(g, &buf, @intCast(n), font, &r, fmt.?, brush.?);
}

fn measure(g: *w.GpGraphics, s: []const u8, font: *w.GpFont) f32 {
    var buf: [512]u16 = undefined;
    const n = std.unicode.utf8ToUtf16Le(&buf, s) catch return 0;
    var fmt: ?*w.GpStringFormat = null;
    _ = w.GdipCreateStringFormat(0x1000 | 0x0800, 0, &fmt);
    defer _ = w.GdipDeleteStringFormat(fmt.?);
    var out: w.RectF = .{ .x = 0, .y = 0, .w = 0, .h = 0 };
    _ = w.GdipMeasureString(g, &buf, @intCast(n), font, &.{ .x = 0, .y = 0, .w = 4000, .h = 200 }, fmt.?, &out, null, null);
    return out.w;
}
