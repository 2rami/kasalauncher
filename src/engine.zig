//! 엔진 — 앱마다 설치된 판·최신 판·진행 상태를 쥐고, 뒤 스레드 하나가 확인과 설치를 차례로 한다.
//! 화면(맥 Swift·Windows Win32)과 CLI 가 같은 엔진을 쓰고, 상태는 JSON 한 덩이로 읽어 간다.
const std = @import("std");
const Io = std.Io;
const catalog = @import("catalog.zig");
const github = @import("github.zig");
const download = @import("download.zig");
const platform = @import("platform.zig");
const fleet = @import("fleet.zig");
const channel = @import("channel.zig");
const brand = @import("brand.zig");
const builtin = @import("builtin");

/// `unknown` 은 최신 판을 아직 한 번도 못 읽은 것, `failed` 는 설치가 실패한 것이다.
/// `local` — 받아 올 곳이 없는 앱이 깔려 있다(`catalog.App.local`). 열기만 한다.
pub const Status = enum { checking, not_installed, update_available, up_to_date, unreleased, unsupported, unknown, failed, local };
pub const Phase = enum { idle, queued, waiting_quit, downloading, verifying, installing };

pub fn Text(comptime n: usize) type {
    return struct {
        buf: [n]u8 = undefined,
        len: usize = 0,

        pub fn set(self: *@This(), s: []const u8) void {
            self.len = @min(s.len, n);
            @memcpy(self.buf[0..self.len], s[0..self.len]);
        }
        pub fn get(self: *const @This()) []const u8 {
            return self.buf[0..self.len];
        }
    };
}

const AppState = struct {
    installed: Text(40) = .{},
    installed_dir: Text(1024) = .{},
    latest: Text(40) = .{},
    asset_name: Text(200) = .{},
    asset_url: Text(1024) = .{},
    digest: ?[32]u8 = null,
    size: u64 = 0,
    status: Status = .checking,
    phase: Phase = .idle,
    message: Text(240) = .{},
    progress: download.Progress = .{},
};

pub const Options = struct {
    /// 있으면 그 폴더만 보고 그 폴더에 설치한다(시험용 격리). 없으면 `~/Applications`·`/Applications`.
    apps_dir: ?[]const u8 = null,
    cache_dir: []const u8,
    home: []const u8,
    catalog_json: []const u8 = catalog.default_json,
    lang: brand.Lang = .ko,
    /// 돌고 있는 런처의 `.app`. 있어야 런처가 스스로 업데이트한다 — 개발 실행·시험엔 없다.
    self_bundle: ?[]const u8 = null,
};

/// 한꺼번에 받는 앱 수. 카탈로그가 여섯 남짓이라 거의 다 함께 받고, GitHub 다운로드 한도에도 안 닿는다.
const max_parallel = 4;

pub const Engine = struct {
    gpa: std.mem.Allocator,
    io: Io,
    arena: std.heap.ArenaAllocator,
    cat: catalog.Catalog,
    /// 화면 글(한국어·영어 중 고른 것). 엔진이 남기는 알림·오류도 이 말로 쓴다.
    look: brand.Brand,
    apps: []AppState,
    dirs: []const []const u8,
    default_dest: []const u8,
    cache_dir: []const u8,
    home: []const u8,

    mutex: Io.Mutex = .init,
    checking: bool = false,
    checked_at_ms: i64 = 0,
    last_error: Text(240) = .{},
    queue: [32]usize = undefined,
    queue_len: usize = 0,
    refresh_wanted: bool = true,
    stop: std.atomic.Value(bool) = .init(false),
    worker: ?Io.Future(void) = null,
    /// 받기·설치 중인 앱들. 받기는 앱마다 따로 돌고(한 앱이 수백 MB 라 차례로 받으면 「모두 업데이트」가 앱 수만큼 길었다),
    /// 바꿔 넣기만 `swap` 으로 하나씩 한다 — Windows MSI 는 둘이 동시에 못 돈다.
    jobs: Io.Group = .init,
    running: usize = 0,
    swap: Io.Mutex = .init,
    self_bundle: []const u8 = "",
    /// 런처가 제 번들을 새 판으로 바꿔 넣었으면 그 `.app` — 화면이 그것을 띄우고 스스로 끝난다.
    restart: Text(1024) = .{},
    /// 로그인했으면 내 기기들 묶음. 상태 JSON 에 같이 싣는다.
    fleet: ?*fleet.Fleet = null,

    pub fn create(gpa: std.mem.Allocator, io: Io, options: Options) !*Engine {
        const e = try gpa.create(Engine);
        errdefer gpa.destroy(e);
        e.* = .{
            .gpa = gpa,
            .io = io,
            .arena = .init(gpa),
            .cat = undefined,
            .look = undefined,
            .apps = &.{},
            .dirs = &.{},
            .default_dest = "",
            .cache_dir = "",
            .home = "",
        };
        errdefer e.arena.deinit();
        const a = e.arena.allocator();
        e.cat = try catalog.parse(a, try a.dupe(u8, options.catalog_json));
        e.look = try brand.parse(a, options.lang);
        e.apps = try a.alloc(AppState, e.cat.apps.len);
        for (e.apps) |*s| s.* = .{};
        e.cache_dir = try a.dupe(u8, options.cache_dir);
        if (options.self_bundle) |b| e.self_bundle = try a.dupe(u8, b);
        e.home = try a.dupe(u8, options.home);
        if (options.apps_dir) |d| {
            const dir = try a.dupe(u8, d);
            e.dirs = try a.dupe([]const u8, &.{dir});
            e.default_dest = dir;
        } else if (builtin.os.tag == .windows) {
            // Windows 는 설치 목록과 카탈로그의 폴더로 찾는다 — 격리 폴더가 없을 때 `dirs` 는 비어 있어야 한다.
            e.dirs = &.{};
        } else {
            const user_apps = try std.fmt.allocPrint(a, "{s}/Applications", .{options.home});
            e.dirs = try a.dupe([]const u8, &.{ user_apps, "/Applications" });
            e.default_dest = user_apps;
        }
        return e;
    }

    /// 뒤 일꾼은 엔진의 Io 가 띄운 스레드에서 돈다.
    pub fn start(e: *Engine) !void {
        e.worker = try e.io.concurrent(run, .{e});
    }

    pub fn destroy(e: *Engine) void {
        e.stop.store(true, .release);
        if (e.worker) |*w| w.await(e.io);
        e.jobs.cancel(e.io);
        e.arena.deinit();
        e.gpa.destroy(e);
    }

    pub fn requestRefresh(e: *Engine) void {
        e.mutex.lockUncancelable(e.io);
        defer e.mutex.unlock(e.io);
        e.refresh_wanted = true;
    }

    pub fn requestInstall(e: *Engine, id: []const u8) !void {
        e.mutex.lockUncancelable(e.io);
        defer e.mutex.unlock(e.io);
        const i = e.indexOf(id) orelse return error.UnknownApp;
        try e.enqueueLocked(i);
    }

    pub fn requestInstallAll(e: *Engine) usize {
        e.mutex.lockUncancelable(e.io);
        defer e.mutex.unlock(e.io);
        var n: usize = 0;
        for (e.apps, 0..) |s, i| {
            if (s.status != .update_available) continue;
            e.enqueueLocked(i) catch continue;
            n += 1;
        }
        return n;
    }

    fn enqueueLocked(e: *Engine, i: usize) !void {
        const s = &e.apps[i];
        if (s.phase != .idle) return;
        switch (s.status) {
            .update_available, .not_installed, .failed => {},
            else => return error.NothingToInstall,
        }
        if (s.asset_url.len == 0 or s.digest == null) return error.NothingToInstall;
        if (e.queue_len == e.queue.len) return error.QueueFull;
        e.queue[e.queue_len] = i;
        e.queue_len += 1;
        s.phase = .queued;
        s.message.set("");
    }

    fn indexOf(e: *Engine, id: []const u8) ?usize {
        for (e.cat.apps, 0..) |app, i| if (std.mem.eql(u8, app.id, id)) return i;
        return null;
    }

    fn run(e: *Engine) void {
        while (!e.stop.load(.acquire)) {
            e.mutex.lockUncancelable(e.io);
            const want_refresh = e.refresh_wanted;
            e.refresh_wanted = false;
            const next: ?usize = if (e.queue_len > 0 and e.running < max_parallel) blk: {
                const i = e.queue[0];
                std.mem.copyForwards(usize, e.queue[0 .. e.queue_len - 1], e.queue[1..e.queue_len]);
                e.queue_len -= 1;
                e.running += 1;
                break :blk i;
            } else null;
            e.mutex.unlock(e.io);

            if (want_refresh) e.refresh();
            // 스레드를 못 얻으면 이 일꾼이 직접 한다 — 예전처럼 차례로.
            if (next) |i| e.jobs.concurrent(e.io, installTask, .{ e, i }) catch installTask(e, i);
            e.retryWaiting();
            // 다 끝난 묶음의 자원을 걷는다. 새 일은 이 일꾼만 띄우니 0 을 본 뒤 끼어들 일이 없다.
            e.mutex.lockUncancelable(e.io);
            const idle = e.running == 0;
            e.mutex.unlock(e.io);
            if (idle) e.jobs.await(e.io) catch {};
            if (!want_refresh and next == null) e.io.sleep(.fromMilliseconds(250), .awake) catch {};
        }
    }

    /// 다 확인한 뒤에야 한 번에 바꾸지 않고 앱마다 바로 적는다 — 화면이 하나씩 채워진다.
    pub fn refresh(e: *Engine) void {
        e.mutex.lockUncancelable(e.io);
        e.checking = true;
        e.last_error.set("");
        e.mutex.unlock(e.io);

        var client: std.http.Client = .{ .allocator = e.gpa, .io = e.io };
        defer client.deinit();
        for (e.cat.apps, 0..) |app, i| {
            var arena_state: std.heap.ArenaAllocator = .init(e.gpa);
            defer arena_state.deinit();
            const arena = arena_state.allocator();

            const s = if (app.launcher) e.selfSpec(app) else platform.spec(app);
            const installed = if (s) |sp| platform.findInstalled(arena, e.io, if (app.launcher) &.{std.fs.path.dirname(e.self_bundle) orelse ""} else e.dirs, sp) else null;
            var latest: ?github.Latest = null;
            var failure: ?anyerror = null;
            if (s) |sp| if (!app.local) {
                if (app.channel) |base| {
                    latest = channel.fetchLatest(arena, &client, base, sp.asset) catch |err| blk: {
                        failure = err;
                        break :blk null;
                    };
                } else if (github.fetchReleases(arena, &client, app.repo, e.cache_dir)) |got| {
                    latest = github.pickLatest(got.releases, app, sp.asset);
                    if (got.stale) failure = error.RateLimited;
                } else |err| failure = err;
            };

            e.mutex.lockUncancelable(e.io);
            defer e.mutex.unlock(e.io);
            const st = &e.apps[i];
            if (st.phase != .idle) continue;
            st.installed.set(if (installed) |x| x.version else "");
            st.installed_dir.set(if (installed) |x| x.dir else "");
            if (latest) |l| {
                st.latest.set(l.version);
                st.asset_name.set(l.asset.name);
                st.asset_url.set(l.asset.browser_download_url);
                st.digest = github.digestBytes(l.asset.digest);
                st.size = l.asset.size;
            } else if (failure == null) {
                st.latest.set("");
                st.asset_url.set("");
                st.digest = null;
            }
            st.status = if (s == null)
                .unsupported
            else if (app.local)
                (if (installed == null) .not_installed else .local)
            else if (failure != null and st.latest.len == 0)
                .unknown
            else if (st.latest.len == 0)
                .unreleased
            else if (installed == null)
                .not_installed
            else if (catalog.compareVersions(st.installed.get(), st.latest.get()) == .lt)
                .update_available
            else
                .up_to_date;
            st.message.set("");
            // 창구 앱의 실패는 그 줄에만 — GitHub 한도 같은 판 전체 알림과 섞지 않는다. 런처 자신은 줄이 안 보이니 남기지 않는다.
            if (failure) |err| if (app.launcher) {} else if (app.channel != null) st.message.set(e.look.t(errKey(err))) else e.last_error.set(e.look.t(errKey(err)));
            if (app.launcher and st.status == .update_available) e.enqueueLocked(i) catch {};
        }

        e.mutex.lockUncancelable(e.io);
        defer e.mutex.unlock(e.io);
        e.checking = false;
        e.checked_at_ms = Io.Timestamp.now(e.io, .real).toMilliseconds();
    }

    /// 런처 자신의 설치 규칙 — 돌고 있는 번들이 카탈로그의 그 이름일 때만. 아니면(개발 실행) 스스로 안 바꾼다.
    fn selfSpec(e: *const Engine, app: catalog.App) ?platform.Spec {
        const sp = platform.spec(app) orelse return null;
        if (e.self_bundle.len == 0 or !std.mem.eql(u8, std.fs.path.basename(e.self_bundle), sp.name)) return null;
        return sp;
    }

    fn installTask(e: *Engine, i: usize) void {
        defer {
            e.mutex.lockUncancelable(e.io);
            e.running -= 1;
            e.mutex.unlock(e.io);
        }
        e.installOne(i);
    }

    fn installOne(e: *Engine, i: usize) void {
        var arena_state: std.heap.ArenaAllocator = .init(e.gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const app = e.cat.apps[i];
        const sp = (if (app.launcher) e.selfSpec(app) else platform.spec(app)) orelse return e.finish(i, error.UnsupportedPlatform);

        e.mutex.lockUncancelable(e.io);
        const st = &e.apps[i];
        const url = arena.dupe(u8, st.asset_url.get()) catch return e.finishLocked(i, error.OutOfMemory);
        const asset_name = arena.dupe(u8, st.asset_name.get()) catch return e.finishLocked(i, error.OutOfMemory);
        const installed_dir = arena.dupe(u8, st.installed_dir.get()) catch return e.finishLocked(i, error.OutOfMemory);
        const digest = st.digest orelse return e.finishLocked(i, error.MissingChecksum);
        st.phase = .downloading;
        e.mutex.unlock(e.io);
        const dest_dir = if (installed_dir.len > 0) installed_dir else platform.freshDest(arena, e.dirs, sp, e.default_dest) catch |err| return e.finish(i, err);

        // 스스로 업데이트하는 앱이 돌고 있으면 바꿔 끼우지 않고 깨우기만 한다 — 앱의 바꿔 끼우기 도우미와 둘이 같은 폴더를 다투지 않게.
        // 스스로 못 하는 옛 판이면 거절하니, 그때는 받아 두고 꺼지기를 기다린다.
        if (!app.launcher and app.channel != null and installed_dir.len > 0 and platform.isRunning(e.gpa, e.io, dest_dir, sp)) {
            if (platform.askSelfUpdate(e.gpa, e.io, e.home, dest_dir, sp)) |_| return e.note(i, e.look.t("self_update_note")) else |_| {}
        }

        // 그 OS 의 구분자로 잇는다 — Windows 에서 `…\KasaLauncher/downloads/x.msi` 처럼 섞이면 msiexec 가 꾸러미를 못 연다.
        const work_dir = std.fs.path.join(arena, &.{ e.cache_dir, "work", app.id }) catch return e.finish(i, error.OutOfMemory);
        const downloads = std.fs.path.join(arena, &.{ e.cache_dir, "downloads" }) catch return e.finish(i, error.OutOfMemory);
        Io.Dir.cwd().createDirPath(e.io, downloads) catch |err| return e.finish(i, err);
        const package = std.fs.path.join(arena, &.{ downloads, asset_name }) catch return e.finish(i, error.OutOfMemory);
        download.fetchVerified(e.gpa, e.io, url, package, digest, &st.progress) catch |err| return e.finish(i, err);

        // 런처는 늘 돌고 있다 — 꺼지기를 기다리지 않고 바꿔 넣은 뒤 새 판으로 다시 뜬다(바꿔 넣는 동안 이 프로세스는 옛 파일로 산다).
        if (!app.launcher and platform.isRunning(e.gpa, e.io, dest_dir, sp)) {
            e.mutex.lockUncancelable(e.io);
            defer e.mutex.unlock(e.io);
            st.phase = .waiting_quit;
            st.message.set(e.look.t("quit_to_swap"));
            return;
        }
        e.swap.lockUncancelable(e.io);
        defer e.swap.unlock(e.io);
        e.setPhase(i, .installing);
        platform.install(e.gpa, e.io, sp, .{ .package = package, .dest_dir = dest_dir, .work_dir = work_dir, .home = e.home }) catch |err| return e.finish(i, err);
        if (app.launcher) {
            const fresh = platform.appPath(arena, dest_dir, sp) catch return e.finish(i, error.OutOfMemory);
            e.mutex.lockUncancelable(e.io);
            e.restart.set(fresh);
            e.mutex.unlock(e.io);
        }
        e.finish(i, null);
        e.requestRefresh();
    }

    /// 실행 중이라 미룬 설치는 그 앱이 꺼지면 다시 줄에 선다. 받은 파일은 남아 있어 해시만 다시 본다.
    fn retryWaiting(e: *Engine) void {
        for (e.cat.apps, 0..) |app, i| {
            e.mutex.lockUncancelable(e.io);
            const waiting = e.apps[i].phase == .waiting_quit;
            var dir_buf: [1024]u8 = undefined;
            const dir_len = e.apps[i].installed_dir.len;
            @memcpy(dir_buf[0..dir_len], e.apps[i].installed_dir.get());
            e.mutex.unlock(e.io);
            if (!waiting) continue;
            const sp = platform.spec(app) orelse continue;
            if (platform.isRunning(e.gpa, e.io, if (dir_len > 0) dir_buf[0..dir_len] else e.default_dest, sp)) continue;
            e.mutex.lockUncancelable(e.io);
            defer e.mutex.unlock(e.io);
            e.apps[i].phase = .idle;
            e.enqueueLocked(i) catch {};
        }
    }

    fn setPhase(e: *Engine, i: usize, phase: Phase) void {
        e.mutex.lockUncancelable(e.io);
        defer e.mutex.unlock(e.io);
        e.apps[i].phase = phase;
    }

    /// 판은 그대로 두고 한 줄 알림만 남기고 끝낸다.
    fn note(e: *Engine, i: usize, text: []const u8) void {
        e.mutex.lockUncancelable(e.io);
        defer e.mutex.unlock(e.io);
        e.apps[i].phase = .idle;
        e.apps[i].message.set(text);
    }

    fn finish(e: *Engine, i: usize, err: ?anyerror) void {
        e.mutex.lockUncancelable(e.io);
        e.finishLocked(i, err);
    }

    fn finishLocked(e: *Engine, i: usize, err: ?anyerror) void {
        defer e.mutex.unlock(e.io);
        const st = &e.apps[i];
        st.phase = .idle;
        if (err) |x| {
            st.status = .failed;
            st.message.set(e.look.t(errKey(x)));
        } else {
            st.message.set("");
        }
    }

    pub fn stateJson(e: *Engine, gpa: std.mem.Allocator) ![]u8 {
        e.mutex.lockUncancelable(e.io);
        defer e.mutex.unlock(e.io);
        const AppView = struct {
            id: []const u8,
            name: []const u8,
            tagline: []const u8,
            installed: ?[]const u8,
            latest: ?[]const u8,
            status: Status,
            phase: Phase,
            progress: ?f64,
            size: u64,
            path: ?[]const u8,
            message: []const u8,
        };
        var views: std.ArrayList(AppView) = .empty;
        defer views.deinit(gpa);
        var paths: std.ArrayList([]u8) = .empty;
        defer {
            for (paths.items) |p| gpa.free(p);
            paths.deinit(gpa);
        }
        for (e.apps, e.cat.apps) |*st, app| {
            // 받아 올 곳이 없는 앱은 깔린 기기에만 선다 — 「설치」를 내밀 수 없다. 런처 자신은 줄로 안 세운다.
            if (app.local and st.status != .local) continue;
            if (app.launcher) continue;
            const total = st.progress.total.load(.monotonic);
            const done = st.progress.done.load(.monotonic);
            var path: ?[]const u8 = null;
            if (st.installed_dir.len > 0) if (platform.spec(app)) |sp| {
                const p = try platform.appPath(gpa, st.installed_dir.get(), sp);
                try paths.append(gpa, p);
                path = p;
            };
            try views.append(gpa, .{
                .id = app.id,
                .name = e.appName(app),
                .tagline = if (e.look.lang == .en and app.tagline_en.len > 0) app.tagline_en else app.tagline,
                .installed = if (st.installed.len > 0) st.installed.get() else null,
                .latest = if (st.latest.len > 0) st.latest.get() else null,
                .status = st.status,
                .phase = st.phase,
                .progress = if (st.phase == .downloading and total > 0) @as(f64, @floatFromInt(done)) / @as(f64, @floatFromInt(total)) else null,
                .size = st.size,
                .path = path,
                .message = st.message.get(),
            });
        }
        return std.json.Stringify.valueAlloc(gpa, .{
            .os = platform.os_key,
            .lang = e.look.lang,
            .checking = e.checking,
            .checked_at_ms = e.checked_at_ms,
            .@"error" = e.last_error.get(),
            .apps = views.items,
            .fleet = FleetView{ .f = e.fleet },
            .restart = if (e.restart.len > 0) e.restart.get() else null,
        }, .{});
    }

    pub fn appName(e: *const Engine, app: catalog.App) []const u8 {
        return if (e.look.lang == .en and app.name_en.len > 0) app.name_en else app.name;
    }

    /// 관문에 올리는 이 기기 판(`PUT /relay/launcher/state`). 다른 기기 화면에 그대로 뜬다.
    pub fn reportJson(e: *Engine, gpa: std.mem.Allocator, device_name: []const u8) ![]u8 {
        e.mutex.lockUncancelable(e.io);
        defer e.mutex.unlock(e.io);
        const Report = struct {
            id: []const u8,
            name: []const u8,
            installed: ?[]const u8,
            latest: ?[]const u8,
            status: Status,
            phase: Phase,
            progress: f64,
            message: []const u8,
        };
        var reports: std.ArrayList(Report) = .empty;
        defer reports.deinit(gpa);
        for (e.apps, e.cat.apps) |*st, app| {
            // 다른 기기에서 손댈 수 없는 앱이라 올리지 않는다.
            if (app.local or app.launcher) continue;
            const total = st.progress.total.load(.monotonic);
            const done = st.progress.done.load(.monotonic);
            const fraction: f64 = if (st.phase == .downloading and total > 0) @as(f64, @floatFromInt(done)) / @as(f64, @floatFromInt(total)) else 0;
            try reports.append(gpa, .{
                .id = app.id,
                .name = e.appName(app),
                .installed = if (st.installed.len > 0) st.installed.get() else null,
                .latest = if (st.latest.len > 0) st.latest.get() else null,
                .status = st.status,
                .phase = st.phase,
                // 100 단계로 줄여 올린다 — 받는 동안 바이트마다 판이 바뀐 것으로 보이지 않게.
                .progress = @round(fraction * 100) / 100,
                .message = st.message.get(),
            });
        }
        return std.json.Stringify.valueAlloc(gpa, .{ .name = device_name, .os = platform.os_key, .apps = reports.items }, .{});
    }
};

const FleetView = struct {
    f: ?*fleet.Fleet,

    pub fn jsonStringify(self: FleetView, w: *std.json.Stringify) !void {
        if (self.f) |f| try f.writeView(w) else try w.write(null);
    }
};

/// 오류의 글 열쇠(`brand.json` 의 `err_*`). 화면 말은 그 화면이 고른 언어로 찾는다.
pub fn errKey(err: anyerror) []const u8 {
    return switch (err) {
        error.RateLimited => "err_rate_limited",
        error.RepoNotFound => "err_repo_not_found",
        error.ChecksumMismatch => "err_checksum",
        error.MissingChecksum => "err_missing_checksum",
        error.SignatureInvalid => "err_signature",
        error.WrongSigningTeam => "err_team",
        error.BundleNotInImage => "err_bundle_missing",
        error.UnsupportedPlatform => "err_unsupported",
        error.CommandFailed => "err_command",
        error.ElevationDeclined => "err_elevation",
        error.InstallerBusy => "err_busy",
        error.NotPublished => "err_not_published",
        error.BadManifest => "err_bad_manifest",
        error.UnpackFailed => "err_unpack",
        error.BuildRecordMissing, error.WrongPlatform => "err_build_record",
        error.TestBuild => "err_test_build",
        error.NoInstallFolder => "err_no_folder",
        else => "err_network",
    };
}
