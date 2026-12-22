//! 엔진 — 앱마다 설치된 버전·최신 버전·진행 상태를 쥐고, 뒤 스레드 하나가 확인과 설치를 차례로 한다.
//! 화면(맥 Swift·Windows Win32)과 CLI 가 같은 엔진을 쓰고, 상태는 JSON 한 덩이로 읽어 간다.
const std = @import("std");
const Io = std.Io;
const catalog = @import("catalog.zig");
const github = @import("github.zig");
const download = @import("download.zig");
const platform = @import("platform.zig");
const fleet = @import("fleet.zig");
const channel = @import("channel.zig");
const channels = @import("channels.zig");
const manifest = @import("manifest.zig");
const brand = @import("brand.zig");
const kasaterm = @import("kasaterm.zig");
const builtin = @import("builtin");

/// `unknown` 은 최신 버전을 아직 한 번도 못 읽은 것, `failed` 는 설치가 실패한 것이다.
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
    selection: ?catalog.ReleaseChannel = null,
    generation: u64 = 0,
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

    fn selected(st: *const AppState) catalog.ReleaseChannel {
        return st.selection orelse .stable;
    }

    fn clearAsset(st: *AppState) void {
        st.latest.set("");
        st.asset_name.set("");
        st.asset_url.set("");
        st.digest = null;
        st.size = 0;
    }
};

const Ticket = struct { i: usize, generation: u64 };

pub const Options = struct {
    /// 있으면 그 폴더만 보고 그 폴더에 설치한다(시험용 격리). 없으면 `~/Applications`·`/Applications`.
    apps_dir: ?[]const u8 = null,
    cache_dir: []const u8,
    config_dir: []const u8,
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
    config_dir: []const u8,
    home: []const u8,

    mutex: Io.Mutex = .init,
    checking: bool = false,
    checked_at_ms: i64 = 0,
    last_error: Text(240) = .{},
    queue: [32]Ticket = undefined,
    queue_len: usize = 0,
    refresh_wanted: bool = true,
    channels_ok: bool = true,
    stop: std.atomic.Value(bool) = .init(false),
    worker: ?Io.Future(void) = null,
    pulse: ?Io.Future(void) = null,
    /// 카사텀이 백그라운드에서 돌리는 셸들. null 은 쥐는 프로세스가 없음. `shells_arena` 가 이름을 쥔다.
    shells: ?[]const []const u8 = null,
    shells_arena: std.heap.ArenaAllocator,
    /// 받기·설치 중인 앱들. 받기는 앱마다 따로 돌고(한 앱이 수백 MB 라 차례로 받으면 「모두 업데이트」가 앱 수만큼 길었다),
    /// 바꿔 넣기만 `swap` 으로 하나씩 한다 — Windows MSI 는 둘이 동시에 못 돈다.
    jobs: Io.Group = .init,
    running: usize = 0,
    swap: Io.Mutex = .init,
    self_bundle: []const u8 = "",
    /// 런처가 제 번들을 새 버전으로 바꿔 넣었으면 그 `.app` — 화면이 그것을 띄우고 스스로 끝난다.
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
            .shells_arena = .init(gpa),
            .cat = undefined,
            .look = undefined,
            .apps = &.{},
            .dirs = &.{},
            .default_dest = "",
            .cache_dir = "",
            .config_dir = "",
            .home = "",
        };
        errdefer e.arena.deinit();
        const a = e.arena.allocator();
        e.cat = try catalog.parse(a, try a.dupe(u8, options.catalog_json));
        e.look = try brand.parse(a, options.lang);
        e.apps = try a.alloc(AppState, e.cat.apps.len);
        for (e.apps) |*s| s.* = .{};
        e.cache_dir = try a.dupe(u8, options.cache_dir);
        e.config_dir = try a.dupe(u8, options.config_dir);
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
        e.syncChannelsLocked();
        return e;
    }

    /// 뒤 일꾼은 엔진의 Io 가 띄운 스레드에서 돈다.
    pub fn start(e: *Engine) !void {
        e.worker = try e.io.concurrent(run, .{e});
        // 셸 수는 곁들이는 표시다 — 스레드를 못 얻으면 없이 간다.
        e.pulse = e.io.concurrent(watchShells, .{e}) catch null;
    }

    fn watchShells(e: *Engine) void {
        while (true) {
            var arena: std.heap.ArenaAllocator = .init(e.gpa);
            const now = kasaterm.shells(arena.allocator(), e.io, e.home);
            {
                e.mutex.lockUncancelable(e.io);
                defer e.mutex.unlock(e.io);
                std.mem.swap(std.heap.ArenaAllocator, &arena, &e.shells_arena);
                e.shells = now;
            }
            arena.deinit();
            e.io.sleep(.fromSeconds(3), .awake) catch return;
        }
    }

    /// 카사텀 설정 창. 답을 기다리지 않는다.
    pub fn openKasatermSettings(e: *Engine) void {
        e.jobs.concurrent(e.io, settingsTask, .{e}) catch {};
    }

    fn settingsTask(e: *Engine) void {
        // 막 켠 카사텀은 창구를 열기까지 몇 초 걸린다.
        for (0..20) |_| {
            kasaterm.openSettings(e.gpa, e.io, e.home) catch {
                e.io.sleep(.fromMilliseconds(500), .awake) catch return;
                continue;
            };
            return;
        }
    }

    pub fn destroy(e: *Engine) void {
        e.stop.store(true, .release);
        if (e.worker) |*w| w.await(e.io);
        if (e.pulse) |*p| p.cancel(e.io);
        e.jobs.cancel(e.io);
        e.shells_arena.deinit();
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
        e.syncChannelsLocked();
        const i = e.indexOf(id) orelse return error.UnknownApp;
        try e.enqueueLocked(i);
    }

    pub fn requestInstallAll(e: *Engine) usize {
        e.mutex.lockUncancelable(e.io);
        defer e.mutex.unlock(e.io);
        e.syncChannelsLocked();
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
        e.queue[e.queue_len] = .{ .i = i, .generation = s.generation };
        e.queue_len += 1;
        s.phase = .queued;
        s.message.set("");
    }

    fn indexOf(e: *Engine, id: []const u8) ?usize {
        for (e.cat.apps, 0..) |app, i| if (std.mem.eql(u8, app.id, id)) return i;
        return null;
    }

    pub fn setChannel(e: *Engine, id: []const u8, selected: catalog.ReleaseChannel) !void {
        const i = e.indexOf(id) orelse return error.UnknownApp;
        const app = e.cat.apps[i];
        if (!app.selectableChannel() or !availableOnPlatform(app)) return error.UnsupportedChannel;
        const lock = channels.acquire(e.io, e.config_dir, app.id) catch |err| {
            e.noteChannelError(i, err);
            return err;
        };
        defer lock.close(e.io);
        const writer_lock = channels.acquire(e.io, e.config_dir, null) catch |err| {
            e.noteChannelError(i, err);
            return err;
        };
        defer writer_lock.close(e.io);
        e.mutex.lockUncancelable(e.io);
        defer e.mutex.unlock(e.io);
        e.saveChannelLocked(app.id, selected) catch |err| {
            e.apps[i].message.set(e.look.t("err_channel_settings"));
            return err;
        };
    }

    pub fn getChannel(e: *Engine, id: []const u8) !catalog.ReleaseChannel {
        const i = e.indexOf(id) orelse return error.UnknownApp;
        const app = e.cat.apps[i];
        if (!app.selectableChannel() or !availableOnPlatform(app)) return error.UnsupportedChannel;
        e.mutex.lockUncancelable(e.io);
        defer e.mutex.unlock(e.io);
        e.syncChannelsLocked();
        if (!e.channels_ok) return error.ChannelSettings;
        return e.apps[i].selected();
    }

    fn noteChannelError(e: *Engine, i: usize, err: anyerror) void {
        e.mutex.lockUncancelable(e.io);
        defer e.mutex.unlock(e.io);
        e.apps[i].message.set(e.look.t(if (err == error.WouldBlock) "err_channel_installing" else "err_channel_settings"));
    }

    fn saveChannelLocked(e: *Engine, id: []const u8, selected: catalog.ReleaseChannel) !void {
        var arena: std.heap.ArenaAllocator = .init(e.gpa);
        defer arena.deinit();
        const a = arena.allocator();
        var choices = try channels.read(a, e.io, e.config_dir);
        if (choices.map.get(id) != selected) {
            try choices.map.put(a, id, selected);
            try channels.write(a, e.io, e.config_dir, choices);
        }
        e.applyChannelsLocked(choices, true);
    }

    fn syncChannelsLocked(e: *Engine) void {
        var arena: std.heap.ArenaAllocator = .init(e.gpa);
        defer arena.deinit();
        const choices = channels.read(arena.allocator(), e.io, e.config_dir) catch {
            e.applyChannelsLocked(.{}, false);
            return;
        };
        e.applyChannelsLocked(choices, true);
    }

    fn applyChannelsLocked(e: *Engine, choices: std.json.ArrayHashMap(catalog.ReleaseChannel), readable: bool) void {
        const validity_changed = e.channels_ok != readable;
        e.channels_ok = readable;
        for (e.cat.apps, e.apps, 0..) |app, *st, i| {
            if (!app.selectableChannel() or !availableOnPlatform(app)) continue;
            const selection = if (readable) choices.map.get(app.id) else st.selection;
            if (!validity_changed and selection == st.selection) continue;
            st.selection = selection;
            st.generation += 1;
            st.clearAsset();
            st.status = if (readable) .checking else .unknown;
            st.message.set(if (readable) "" else e.look.t("err_channel_settings"));
            if (st.phase == .queued or st.phase == .waiting_quit) st.phase = .idle;
            var n: usize = 0;
            for (e.queue[0..e.queue_len]) |ticket| {
                if (ticket.i == i) continue;
                e.queue[n] = ticket;
                n += 1;
            }
            e.queue_len = n;
            e.refresh_wanted = true;
        }
    }

    fn availableOnPlatform(app: catalog.App) bool {
        return platform.spec(app) != null and (!app.manifest or manifest.platform_key != null);
    }

    fn run(e: *Engine) void {
        while (!e.stop.load(.acquire)) {
            e.mutex.lockUncancelable(e.io);
            e.syncChannelsLocked();
            const want_refresh = e.refresh_wanted;
            e.refresh_wanted = false;
            const next: ?Ticket = if (e.queue_len > 0 and e.running < max_parallel) blk: {
                const ticket = e.queue[0];
                std.mem.copyForwards(Ticket, e.queue[0 .. e.queue_len - 1], e.queue[1..e.queue_len]);
                e.queue_len -= 1;
                e.running += 1;
                break :blk ticket;
            } else null;
            e.mutex.unlock(e.io);

            if (want_refresh) e.refresh();
            // 스레드를 못 얻으면 이 일꾼이 직접 한다 — 예전처럼 차례로.
            if (next) |ticket| e.jobs.concurrent(e.io, installTask, .{ e, ticket }) catch installTask(e, ticket);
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
        e.syncChannelsLocked();
        e.checking = true;
        e.last_error.set("");
        e.mutex.unlock(e.io);

        var client: std.http.Client = .{ .allocator = e.gpa, .io = e.io };
        defer client.deinit();
        for (e.cat.apps, 0..) |app, i| {
            var arena_state: std.heap.ArenaAllocator = .init(e.gpa);
            defer arena_state.deinit();
            const arena = arena_state.allocator();

            const s = if (app.launcher) e.selfSpec(app) else if (availableOnPlatform(app)) platform.spec(app) else null;
            const installed = if (s) |sp| platform.findInstalled(arena, e.io, if (app.launcher) &.{std.fs.path.dirname(e.self_bundle) orelse ""} else e.dirs, sp) else null;
            e.mutex.lockUncancelable(e.io);
            const selected = e.apps[i].selected();
            const generation = e.apps[i].generation;
            const bad_settings = app.selectableChannel() and !e.channels_ok;
            e.mutex.unlock(e.io);
            var latest: ?github.Latest = null;
            var failure: ?anyerror = null;
            if (s) |sp| if (!app.local) {
                if (bad_settings) {
                    failure = error.ChannelSettings;
                } else if (app.manifest) {
                    latest = if (loadManifest(arena, &client, app, selected)) |verified| verified.latest else |err| blk: {
                        failure = err;
                        break :blk null;
                    };
                } else if (app.channel) |base| {
                    latest = channel.fetchLatest(arena, &client, base, sp.asset) catch |err| blk: {
                        failure = err;
                        break :blk null;
                    };
                } else if (github.fetchReleases(arena, &client, app.repo, e.cache_dir)) |got| {
                    latest = github.pickLatest(got.releases, app, sp.asset, selected);
                    if (got.stale) failure = error.RateLimited;
                } else |err| failure = err;
            };

            e.mutex.lockUncancelable(e.io);
            defer e.mutex.unlock(e.io);
            const st = &e.apps[i];
            if (st.generation != generation or st.phase != .idle) continue;
            st.installed.set(if (installed) |x| x.version else "");
            st.installed_dir.set(if (installed) |x| x.dir else "");
            if (latest) |l| {
                st.latest.set(l.version);
                st.asset_name.set(l.asset.name);
                st.asset_url.set(l.asset.browser_download_url);
                st.digest = github.digestBytes(l.asset.digest);
                st.size = l.asset.size;
            } else if (failure == null or app.manifest or bad_settings) {
                st.clearAsset();
            }
            const not_published = if (failure) |err| err == error.NotPublished else false;
            st.status = if (s == null)
                .unsupported
            else if (app.local)
                (if (installed == null) .not_installed else .local)
            else if (not_published and app.manifest)
                .unreleased
            else if (failure != null and st.latest.len == 0)
                .unknown
            else if (st.latest.len == 0)
                .unreleased
            else if (installed == null)
                .not_installed
            else if (app.manifest and !manifest.validVersion(installed.?.version))
                .unknown
            else if (isNewer(installed.?.version, st.latest.get()))
                .update_available
            else
                .up_to_date;
            st.message.set("");
            // 창구 앱의 실패는 그 줄에만 — GitHub 한도 같은 판 전체 알림과 섞지 않는다. 런처 자신은 줄이 안 보이니 남기지 않는다.
            if (failure) |err| {
                if (app.manifest or app.channel != null or err == error.ChannelSettings) {
                    st.message.set(e.look.t(if (err == error.NotPublished and selected == .preview) "no_preview" else errKey(err)));
                } else if (!app.launcher) e.last_error.set(e.look.t(errKey(err)));
            } else if (st.status == .unreleased and selected == .preview) {
                st.message.set(e.look.t(if (app.manifest) "no_preview" else "no_github_preview"));
            } else if (st.status == .unknown and app.manifest) {
                st.clearAsset();
                st.message.set(e.look.t("err_installed_version"));
            }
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

    fn installTask(e: *Engine, ticket: Ticket) void {
        const result = e.installOne(ticket) catch |err| InstallResult{ .failed = err };
        e.mutex.lockUncancelable(e.io);
        defer e.mutex.unlock(e.io);
        e.running -= 1;
        const st = &e.apps[ticket.i];
        if (st.generation != ticket.generation) {
            if (st.phase == .downloading or st.phase == .verifying or st.phase == .installing) {
                st.phase = .idle;
                e.refresh_wanted = true;
            }
            return;
        }
        switch (result) {
            .waiting => {
                st.phase = .waiting_quit;
                st.message.set(e.look.t("quit_to_swap"));
            },
            .delegated => {
                st.phase = .idle;
                st.message.set(e.look.t("self_update_note"));
            },
            .finished => {
                st.phase = .idle;
                st.clearAsset();
                st.status = .checking;
                st.message.set("");
                e.refresh_wanted = true;
            },
            .failed => |err| {
                st.phase = .idle;
                st.status = .failed;
                st.message.set(e.look.t(errKey(err)));
                if (err == error.UpdateChanged or err == error.NotNewer or err == error.SelectionChanged) {
                    st.clearAsset();
                    e.refresh_wanted = true;
                }
            },
            .manifest_failed => |err| {
                st.phase = .idle;
                st.clearAsset();
                st.status = if (err == error.NotPublished) .unreleased else .unknown;
                st.message.set(e.look.t(if (err == error.NotPublished and st.selected() == .preview) "no_preview" else errKey(err)));
            },
        }
    }

    const InstallResult = union(enum) { waiting, delegated, finished, failed: anyerror, manifest_failed: anyerror };

    fn installOne(e: *Engine, ticket: Ticket) !InstallResult {
        var arena_state: std.heap.ArenaAllocator = .init(e.gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const app = e.cat.apps[ticket.i];
        const sp = (if (app.launcher) e.selfSpec(app) else platform.spec(app)) orelse return error.UnsupportedPlatform;
        const st = &e.apps[ticket.i];

        const candidate = blk: {
            e.mutex.lockUncancelable(e.io);
            defer e.mutex.unlock(e.io);
            e.syncChannelsLocked();
            if (st.generation != ticket.generation) return error.SelectionChanged;
            const digest = st.digest orelse return error.MissingChecksum;
            st.progress.done.store(0, .monotonic);
            st.progress.total.store(0, .monotonic);
            const snapshot = .{
                .version = try arena.dupe(u8, st.latest.get()),
                .url = try arena.dupe(u8, st.asset_url.get()),
                .file = try arena.dupe(u8, st.asset_name.get()),
                .installed_dir = try arena.dupe(u8, st.installed_dir.get()),
                .size = st.size,
                .selected = st.selected(),
                .digest = digest,
            };
            st.phase = if (app.manifest) .verifying else .downloading;
            break :blk snapshot;
        };

        // 설치를 요청한 시점에도 서명 피드가 응답해야 한다. 대기하던 설치를 다시 시작할 때도 같다.
        const checked = if (app.manifest) blk: {
            var client: std.http.Client = .{ .allocator = e.gpa, .io = e.io };
            defer client.deinit();
            const fresh = loadManifest(arena, &client, app, candidate.selected) catch |err| return .{ .manifest_failed = err };
            const asset = fresh.latest.asset;
            const digest = github.digestBytes(asset.digest) orelse return error.MissingChecksum;
            if (!std.mem.eql(u8, fresh.latest.version, candidate.version) or !std.mem.eql(u8, asset.name, candidate.file) or
                !std.mem.eql(u8, &digest, &candidate.digest) or asset.size != candidate.size) return error.UpdateChanged;
            e.mutex.lockUncancelable(e.io);
            defer e.mutex.unlock(e.io);
            e.syncChannelsLocked();
            if (st.generation != ticket.generation) return error.SelectionChanged;
            st.phase = .downloading;
            break :blk fresh;
        } else null;

        if (app.channel != null and candidate.installed_dir.len > 0 and platform.isRunning(e.gpa, e.io, candidate.installed_dir, sp)) {
            if (platform.askSelfUpdate(e.gpa, e.io, e.home, candidate.installed_dir, sp)) |_| return .delegated else |_| {}
        }

        // 같은 파일 이름으로 새 버전을 게시하거나 두 런처가 동시에 받아도 검증한 바이트를 설치한다.
        const work_dir = try std.fs.path.join(arena, &.{ e.cache_dir, "work", app.id });
        const digest_dir = std.fmt.bytesToHex(candidate.digest, .lower);
        const downloads = try std.fs.path.join(arena, &.{ e.cache_dir, "downloads", app.id, &digest_dir });
        try Io.Dir.cwd().createDirPath(e.io, downloads);
        const package = try std.fs.path.join(arena, &.{ downloads, candidate.file });
        try download.fetchVerified(e.gpa, e.io, if (checked) |m| m.latest.asset.browser_download_url else candidate.url, package, .{
            .digest = candidate.digest,
            .size = if (app.manifest) candidate.size else null,
            .signature = if (checked) |m| try m.assetVerifier(app.id) else null,
        }, &st.progress);

        e.swap.lockUncancelable(e.io);
        defer e.swap.unlock(e.io);
        const lock = if (app.selectableChannel()) channels.acquire(e.io, e.config_dir, app.id) catch |err| switch (err) {
            error.WouldBlock => return error.ChannelInstalling,
            else => return error.ChannelSettings,
        } else null;
        defer if (lock) |guard| guard.close(e.io);
        {
            e.mutex.lockUncancelable(e.io);
            defer e.mutex.unlock(e.io);
            e.syncChannelsLocked();
            if (st.generation != ticket.generation) return error.SelectionChanged;
        }

        const installed = platform.findInstalled(arena, e.io, if (app.launcher) &.{std.fs.path.dirname(e.self_bundle) orelse ""} else e.dirs, sp);
        if (installed) |current| {
            if (app.manifest and !manifest.validVersion(current.version)) return error.InstalledVersionUnknown;
            if (!isNewer(current.version, candidate.version)) return error.NotNewer;
        }
        const dest_dir = if (installed) |current|
            if (current.dir.len > 0) current.dir else try platform.freshDest(arena, e.dirs, sp, e.default_dest)
        else
            try platform.freshDest(arena, e.dirs, sp, e.default_dest);
        if (!app.launcher and platform.isRunning(e.gpa, e.io, dest_dir, sp)) return .waiting;
        {
            e.mutex.lockUncancelable(e.io);
            defer e.mutex.unlock(e.io);
            st.phase = .installing;
        }
        try platform.install(e.gpa, e.io, sp, .{
            .package = package,
            .dest_dir = dest_dir,
            .work_dir = work_dir,
            .home = e.home,
            .expected_version = if (app.manifest) candidate.version else null,
        });
        if (app.launcher) {
            const fresh = try platform.appPath(arena, dest_dir, sp);
            e.mutex.lockUncancelable(e.io);
            e.restart.set(fresh);
            e.mutex.unlock(e.io);
        }
        return .finished;
    }

    /// 받은 파일은 남아 있어 다시 줄에 선 뒤 해시를 다시 본다.
    fn retryWaiting(e: *Engine) void {
        for (e.cat.apps, 0..) |app, i| {
            e.mutex.lockUncancelable(e.io);
            const waiting = e.apps[i].phase == .waiting_quit;
            const generation = e.apps[i].generation;
            const dir = e.apps[i].installed_dir;
            e.mutex.unlock(e.io);
            if (!waiting) continue;
            const sp = platform.spec(app) orelse continue;
            if (platform.isRunning(e.gpa, e.io, if (dir.len > 0) dir.get() else e.default_dest, sp)) continue;
            e.mutex.lockUncancelable(e.io);
            defer e.mutex.unlock(e.io);
            const st = &e.apps[i];
            if (st.phase != .waiting_quit or st.generation != generation or e.queue_len == e.queue.len) continue;
            st.phase = .idle;
            e.enqueueLocked(i) catch {};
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
            channel: ?catalog.ReleaseChannel,
            channel_explicit: bool,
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
                .channel = if (app.selectableChannel() and availableOnPlatform(app)) st.selected() else null,
                .channel_explicit = st.selection != null,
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
            .kasaterm_shells = e.shells,
        }, .{});
    }

    pub fn appName(e: *const Engine, app: catalog.App) []const u8 {
        return if (e.look.lang == .en and app.name_en.len > 0) app.name_en else app.name;
    }

    /// 관문에 올리는 이 기기 버전(`PUT /relay/launcher/state`). 다른 기기 화면에 그대로 뜬다.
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
                // 100 단계로 줄여 올린다 — 받는 동안 바이트마다 버전이 바뀐 것으로 보이지 않게.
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

fn loadManifest(arena: std.mem.Allocator, client: *std.http.Client, app: catalog.App, selected: catalog.ReleaseChannel) !manifest.Verified {
    const verified = try manifest.fetchLatest(arena, client, app, selected);
    const current_os = try platform.osVersion(arena, client.io);
    if (!manifest.numericVersion(current_os) or catalog.compareVersions(current_os, verified.minimum_os) == .lt) return error.MinimumOs;
    return verified;
}

fn isNewer(installed: []const u8, candidate: []const u8) bool {
    if (std.SemanticVersion.parse(installed)) |current| {
        if (std.SemanticVersion.parse(candidate)) |next| return next.order(current) == .gt else |_| {}
    } else |_| {}
    return catalog.compareVersions(installed, candidate) == .lt;
}

/// 오류의 글 열쇠(`brand.json` 의 `err_*`). 화면 말은 그 화면이 고른 언어로 찾는다.
pub fn errKey(err: anyerror) []const u8 {
    return switch (err) {
        error.RateLimited => "err_rate_limited",
        error.RepoNotFound => "err_repo_not_found",
        error.ChecksumMismatch => "err_checksum",
        error.SizeMismatch => "err_asset_size",
        error.MissingChecksum => "err_missing_checksum",
        error.SignatureInvalid => "err_signature",
        error.ManifestSignatureInvalid => "err_manifest_signature",
        error.AssetSignatureInvalid => "err_signature",
        error.ManifestKeyUnavailable => "err_manifest_key",
        error.WrongSigningTeam => "err_team",
        error.BundleNotInImage => "err_bundle_missing",
        error.UnsupportedPlatform => "err_unsupported",
        error.CommandFailed => "err_command",
        error.ElevationDeclined => "err_elevation",
        error.InstallerBusy => "err_busy",
        error.NotPublished => "err_not_published",
        error.BadManifest => "err_bad_manifest",
        error.MinimumOs => "err_minimum_os",
        error.InstalledVersionUnknown => "err_installed_version",
        error.PackageVersionMismatch => "err_package_version",
        error.ChannelSettings => "err_channel_settings",
        error.ChannelInstalling => "err_channel_installing",
        error.UpdateChanged, error.SelectionChanged, error.NotNewer => "err_update_changed",
        error.UnpackFailed => "err_unpack",
        error.BuildRecordMissing, error.WrongPlatform => "err_build_record",
        error.TestBuild => "err_test_build",
        error.NoInstallFolder => "err_no_folder",
        else => "err_network",
    };
}

test "channel writes are shared, atomic and invalidate queued or waiting installs" {
    if (manifest.platform_key == null) return error.SkipZigTest;
    const gpa = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var buf: [1024]u8 = undefined;
    const dir = buf[0..try tmp.dir.realPath(io, &buf)];
    const options: Options = .{ .apps_dir = dir, .config_dir = dir, .cache_dir = dir, .home = dir };
    const e = try Engine.create(gpa, io, options);
    defer e.destroy();
    const other = try Engine.create(gpa, io, options);
    defer other.destroy();

    const i = e.indexOf("kasaterm").?;
    const st = &e.apps[i];
    try std.testing.expectEqual(catalog.ReleaseChannel.stable, st.selected());
    try std.testing.expect(st.selection == null);
    try std.testing.expectError(error.FileNotFound, tmp.dir.access(io, "channels.json", .{}));

    st.status = .update_available;
    st.asset_url.set("https://cdn.kasa.page/file");
    st.digest = @splat(1);
    try e.requestInstall("kasaterm");
    const pending = e.queue[0];

    try other.setChannel("kasadesk", .preview);
    try other.setChannel("kasaterm", .preview);
    try std.testing.expectEqual(catalog.ReleaseChannel.preview, try e.getChannel("kasaterm"));
    try std.testing.expectEqual(@as(usize, 0), e.queue_len);
    try std.testing.expectEqual(Phase.idle, st.phase);
    try std.testing.expect(st.digest == null);
    try std.testing.expectError(error.SelectionChanged, e.installOne(pending));

    st.phase = .waiting_quit;
    try e.setChannel("kasaterm", .stable);
    try std.testing.expectEqual(Phase.idle, st.phase);
    try std.testing.expectEqual(catalog.ReleaseChannel.preview, try other.getChannel("kasadesk"));
    const data = try tmp.dir.readFileAlloc(io, "channels.json", gpa, .limited(1024));
    defer gpa.free(data);
    try std.testing.expectEqualStrings("{\"kasadesk\":\"preview\",\"kasaterm\":\"stable\"}", data);

    st.phase = .downloading;
    const downloading: Ticket = .{ .i = i, .generation = st.generation };
    try other.setChannel("kasaterm", .preview);
    e.running = 1;
    e.installTask(downloading);
    try std.testing.expectEqual(Phase.idle, st.phase);
    try std.testing.expect(st.digest == null);
    try e.setChannel("kasaterm", .stable);

    const guard = try channels.acquire(io, dir, "kasaterm");
    defer guard.close(io);
    try std.testing.expectError(error.WouldBlock, other.setChannel("kasaterm", .preview));
    try std.testing.expectEqual(catalog.ReleaseChannel.stable, try other.getChannel("kasaterm"));
    try other.setChannel("kasadesk", .stable);
    try std.testing.expectError(error.UnsupportedChannel, e.setChannel("kasa-browser", .preview));
}

test "older or equal builds cannot replace a newer installed build" {
    try std.testing.expect(!isNewer("2.0.0-rc.2", "2.0.0-rc.1"));
    try std.testing.expect(!isNewer("2.0.0", "2.0.0-rc.2"));
    try std.testing.expect(!isNewer("2.0.0+one", "2.0.0+two"));
    try std.testing.expect(!isNewer("2.0.1", "2.0.0"));
    try std.testing.expect(isNewer("2.0.0-rc.2", "2.0.0"));
    try std.testing.expect(!isNewer("2026.11.27.0143", "2026.11.27.0142"));
    try std.testing.expect(isNewer("2026.11.27.0143", "2026.11.27.0144"));
}
