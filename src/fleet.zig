//! 내 기기들 — 카사 계정으로 로그인한 런처끼리 서로의 앱 판을 보고, 다른 기기에 업데이트를 맡긴다.
//! 관문 쪽 규약은 카사텀 레포 `crates/kasa-gateway/src/gateway_launcher.rs`.
//!
//! - 로그인은 시스템 브라우저의 Google·GitHub(관문의 PKCE 되돌아오기 로그인). 이 기기 127.0.0.1 의 임의 포트가
//!   일회용 코드를 받고, 그 코드는 이 프로세스만 아는 verifier 가 있어야 토큰이 된다.
//! - 받는 토큰은 런처 전용(`kind: launcher`)이라 카사텀 칸·설정에는 닿지 않는다.
//! - 뒤 일꾼 둘: 하나는 1초마다 이 기기 판이 바뀌었으면(아니어도 1분마다) 올리고 맡긴 일을 보내며,
//!   하나는 관문에 25초씩 걸어 두고 맡겨진 일과 다른 기기 판을 받는다.
//! - 맡겨진 일은 「카탈로그의 그 앱을 최신 판으로」뿐이고, 설치는 이 기기 엔진이 늘 하던 확인(sha256·서명)을 거친다.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const engine = @import("engine.zig");
const relay = @import("relay.zig");
const platform = @import("platform.zig");
const brand = @import("brand.zig");

pub const default_gateway = "https://kasaterm.kasa.page";

pub const AccountState = enum { signed_out, signing_in, signed_in };
pub const Provider = enum { google, github };

const Text = engine.Text;
const b64 = std.base64.url_safe_no_pad.Encoder;

const Outgoing = struct {
    device: Text(80) = .{},
    app: Text(40) = .{},
};

pub const Options = struct {
    gateway: []const u8 = default_gateway,
    config_dir: []const u8,
    device_name: []const u8,
};

const Session = struct {
    gateway: []const u8 = "",
    account: []const u8,
    display_name: ?[]const u8 = null,
    device_id: []const u8 = "",
    token: []const u8,
};

const login_timeout_ms = 5 * 60 * 1000;
const channels_every_ms = 30 * 60 * 1000;
const heartbeat_ms = 60 * 1000;

pub const Fleet = struct {
    gpa: std.mem.Allocator,
    io: Io,
    eng: *engine.Engine,
    arena: std.heap.ArenaAllocator,
    gateway: []const u8,
    config_dir: []const u8,
    device_name: []const u8,
    machine_id: [32]u8 = undefined,
    look: brand.Brand = undefined,

    mutex: Io.Mutex = .init,
    state: AccountState = .signed_out,
    /// 로그인·로그아웃마다 오른다. 그 전에 떠난 요청의 답은 버린다 — 로그아웃 뒤에 늦게 온 답이 되살리지 않게.
    epoch: u64 = 0,
    token: Text(200) = .{},
    account: Text(120) = .{},
    display: Text(120) = .{},
    message: Text(240) = .{},
    synced: ?std.json.Parsed(std.json.Value) = null,
    rev: ?u64 = null,
    outbox: [16]Outgoing = undefined,
    outbox_len: usize = 0,
    logout_token: Text(200) = .{},
    login_wanted: ?Provider = null,
    login_cancel: bool = false,

    stop: std.atomic.Value(bool) = .init(false),
    reporter: ?Io.Future(void) = null,
    poller: ?Io.Future(void) = null,

    pub fn create(gpa: std.mem.Allocator, io: Io, eng: *engine.Engine, options: Options) !*Fleet {
        const f = try gpa.create(Fleet);
        errdefer gpa.destroy(f);
        f.* = .{ .gpa = gpa, .io = io, .eng = eng, .arena = .init(gpa), .gateway = "", .config_dir = "", .device_name = "" };
        errdefer f.arena.deinit();
        const a = f.arena.allocator();
        f.gateway = try a.dupe(u8, std.mem.trimEnd(u8, options.gateway, "/"));
        f.config_dir = try a.dupe(u8, options.config_dir);
        f.device_name = try a.dupe(u8, options.device_name);
        f.look = eng.look;
        Io.Dir.cwd().createDirPath(io, f.config_dir) catch {};
        try f.loadMachineId();
        f.loadSession();
        eng.fleet = f;
        return f;
    }

    pub fn start(f: *Fleet) !void {
        f.reporter = try f.io.concurrent(reportLoop, .{f});
        f.poller = try f.io.concurrent(pollLoop, .{f});
    }

    pub fn destroy(f: *Fleet) void {
        f.stop.store(true, .release);
        if (f.reporter) |*w| _ = w.cancel(f.io);
        if (f.poller) |*w| _ = w.cancel(f.io);
        f.eng.mutex.lockUncancelable(f.io);
        f.eng.fleet = null;
        f.eng.mutex.unlock(f.io);
        if (f.synced) |*s| s.deinit();
        f.arena.deinit();
        f.gpa.destroy(f);
    }

    // ── 화면이 부르는 것 ────────────────────────────────────────────────────────

    pub fn requestLogin(f: *Fleet, provider: Provider) void {
        f.mutex.lockUncancelable(f.io);
        defer f.mutex.unlock(f.io);
        if (f.state != .signed_out) return;
        f.state = .signing_in;
        f.login_wanted = provider;
        f.login_cancel = false;
        f.message.set(f.look.t("browser_login"));
    }

    /// 아이디·비밀번호 로그인(`kasalauncher-cli login`). 화면은 Google·GitHub 만 쓴다.
    pub fn loginPassword(f: *Fleet, account: []const u8, password: []const u8) !void {
        var arena_state: std.heap.ArenaAllocator = .init(f.gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        var client: std.http.Client = .{ .allocator = f.gpa, .io = f.io };
        defer client.deinit();
        const body = try std.json.Stringify.valueAlloc(arena, .{
            .account = account,
            .password = password,
            .kind = "launcher",
            .machine_id = &f.machine_id,
            .label = try f.deviceLabel(arena),
        }, .{});
        const reply = try relay.call(arena, &client, .{ .method = .POST, .url = try f.endpoint(arena, "/relay/login"), .json = body });
        if (reply.status == .unauthorized) return error.BadCredentials;
        if (reply.status != .ok) return error.LoginFailed;
        const s = try std.json.parseFromSliceLeaky(Session, arena, reply.body, .{ .ignore_unknown_fields = true });
        const session: Session = .{ .gateway = f.gateway, .account = s.account, .device_id = s.device_id, .token = s.token };
        try f.saveSession(arena, session);
        f.mutex.lockUncancelable(f.io);
        defer f.mutex.unlock(f.io);
        f.applySessionLocked(session);
    }

    /// 보낼 줄이 비었나 — CLI 가 맡긴 일을 다 보낸 뒤 끝나려고 본다.
    pub fn outboxEmpty(f: *Fleet) bool {
        f.mutex.lockUncancelable(f.io);
        defer f.mutex.unlock(f.io);
        return f.outbox_len == 0;
    }

    pub fn cancelLogin(f: *Fleet) void {
        f.mutex.lockUncancelable(f.io);
        defer f.mutex.unlock(f.io);
        if (f.state == .signing_in) f.login_cancel = true;
    }

    pub fn logout(f: *Fleet) void {
        f.mutex.lockUncancelable(f.io);
        defer f.mutex.unlock(f.io);
        if (f.state != .signed_in) return;
        f.logout_token.set(f.token.get());
        f.signOutLocked("");
    }

    /// 다른 기기(또는 이 기기)에 업데이트를 맡긴다. `app` 이 null 이면 그 기기의 업데이트 전부.
    pub fn requestRemoteInstall(f: *Fleet, device_id: []const u8, app: ?[]const u8) !void {
        f.mutex.lockUncancelable(f.io);
        defer f.mutex.unlock(f.io);
        if (f.state != .signed_in) return error.SignedOut;
        if (f.outbox_len == f.outbox.len) return error.QueueFull;
        var o: Outgoing = .{};
        o.device.set(device_id);
        if (app) |x| o.app.set(x);
        f.outbox[f.outbox_len] = o;
        f.outbox_len += 1;
    }

    /// 이 기기와, 업데이트가 있고 연결된 다른 기기 전부. 맡긴 기기 수(이 기기 포함)를 돌려준다.
    pub fn requestEverywhere(f: *Fleet) usize {
        var n: usize = if (f.eng.requestInstallAll() > 0) 1 else 0;
        f.mutex.lockUncancelable(f.io);
        defer f.mutex.unlock(f.io);
        if (f.state != .signed_in) return n;
        const devices = f.devicesLocked() orelse return n;
        for (devices) |d| {
            const obj = switch (d) {
                .object => |o| o,
                else => continue,
            };
            if (boolField(obj, "current") or !boolField(obj, "online")) continue;
            if (pendingUpdates(obj) == 0) continue;
            const id = stringField(obj, "device_id") orelse continue;
            if (f.outbox_len == f.outbox.len) break;
            var o: Outgoing = .{};
            o.device.set(id);
            f.outbox[f.outbox_len] = o;
            f.outbox_len += 1;
            n += 1;
        }
        return n;
    }

    /// `stateJson` 이 엔진 잠금 안에서 부른다(잠금 순서: 엔진 → 기기 묶음).
    pub fn writeView(f: *Fleet, w: *std.json.Stringify) !void {
        f.mutex.lockUncancelable(f.io);
        defer f.mutex.unlock(f.io);
        try w.beginObject();
        try w.objectField("state");
        try w.write(f.state);
        try w.objectField("name");
        try w.write(if (f.display.len > 0) f.display.get() else f.account.get());
        try w.objectField("message");
        try w.write(f.message.get());
        try w.objectField("device_name");
        try w.write(f.device_name);
        try w.objectField("devices");
        if (f.devicesLocked()) |devices| {
            try w.beginArray();
            for (devices) |d| try w.write(d);
            try w.endArray();
        } else {
            try w.beginArray();
            try w.endArray();
        }
        try w.endObject();
    }

    fn devicesLocked(f: *Fleet) ?[]std.json.Value {
        if (f.state != .signed_in) return null;
        const s = f.synced orelse return null;
        const obj = switch (s.value) {
            .object => |o| o,
            else => return null,
        };
        return switch (obj.get("devices") orelse return null) {
            .array => |a| a.items,
            else => null,
        };
    }

    fn signOutLocked(f: *Fleet, why: []const u8) void {
        f.state = .signed_out;
        f.epoch += 1;
        f.token.set("");
        f.account.set("");
        f.display.set("");
        f.message.set(why);
        f.rev = null;
        f.outbox_len = 0;
        if (f.synced) |*s| s.deinit();
        f.synced = null;
        f.removeSession();
    }

    fn signOutIf(f: *Fleet, epoch: u64, why: []const u8) void {
        f.mutex.lockUncancelable(f.io);
        defer f.mutex.unlock(f.io);
        if (f.epoch == epoch and f.state == .signed_in) f.signOutLocked(why);
    }

    // ── 올리는 일꾼 ─────────────────────────────────────────────────────────────

    fn reportLoop(f: *Fleet) void {
        var client: std.http.Client = .{ .allocator = f.gpa, .io = f.io };
        defer client.deinit();
        var sent: Sent = .{};
        while (!f.stop.load(.acquire)) {
            f.reportOnce(&client, &sent) catch |err| if (err == error.Canceled) return;
            f.io.sleep(.fromMilliseconds(1000), .awake) catch return;
        }
    }

    const Sent = struct {
        hash: u64 = 0,
        at_ms: i64 = 0,
        epoch: ?u64 = null,
        /// 창구 열쇠를 받은 로그인과 그 때. 로그인이 바뀌거나 30분이 지나면 다시 받는다.
        channels_epoch: ?u64 = null,
        channels_at_ms: i64 = 0,
    };

    fn reportOnce(f: *Fleet, client: *std.http.Client, sent: *Sent) !void {
        var arena_state: std.heap.ArenaAllocator = .init(f.gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();

        f.mutex.lockUncancelable(f.io);
        const wanted_login = f.login_wanted;
        f.login_wanted = null;
        const bye = try arena.dupe(u8, f.logout_token.get());
        f.logout_token.set("");
        const signed_in = f.state == .signed_in;
        const token = try arena.dupe(u8, f.token.get());
        const epoch = f.epoch;
        var outbox: [16]Outgoing = undefined;
        const out_n = f.outbox_len;
        @memcpy(outbox[0..out_n], f.outbox[0..out_n]);
        f.outbox_len = 0;
        f.mutex.unlock(f.io);

        if (bye.len > 0) _ = relay.call(arena, client, .{
            .method = .POST,
            .url = try f.endpoint(arena, "/relay/logout"),
            .token = bye,
            .json = "{}",
        }) catch |err| if (err == error.Canceled) return err;
        if (wanted_login) |provider| return f.login(arena, client, provider);
        if (!signed_in) {
            if (sent.channels_epoch != null) {
                _ = f.eng.setChannels(&.{});
                sent.channels_epoch = null;
            }
            return;
        }
        const now_ms = Io.Timestamp.now(f.io, .awake).toMilliseconds();
        if (sent.channels_epoch != epoch or now_ms - sent.channels_at_ms > channels_every_ms) {
            if (try f.fetchChannels(arena, client, token, epoch)) sent.* = .{ .hash = sent.hash, .at_ms = sent.at_ms, .epoch = sent.epoch, .channels_epoch = epoch, .channels_at_ms = now_ms };
        }

        for (outbox[0..out_n]) |o| {
            const body = if (o.app.len > 0)
                try std.json.Stringify.valueAlloc(arena, .{ .app = o.app.get() }, .{})
            else
                "{}";
            const reply = relay.call(arena, client, .{
                .method = .POST,
                .url = try std.fmt.allocPrint(arena, "{s}/relay/launcher/devices/{s}/install", .{ f.gateway, o.device.get() }),
                .token = token,
                .json = body,
            }) catch |err| {
                if (err == error.Canceled) return err;
                f.setMessage(epoch, f.look.t("remote_failed"));
                continue;
            };
            switch (reply.status) {
                .ok => f.setMessage(epoch, ""),
                .unauthorized => return f.signOutIf(epoch, f.look.t("sign_in_again")),
                .conflict => f.setMessage(epoch, f.look.t("device_offline")),
                else => f.setMessage(epoch, f.look.t("remote_failed")),
            }
        }

        const report = try f.eng.reportJson(arena, f.device_name);
        const hash = std.hash.Wyhash.hash(0, report);
        const now = Io.Timestamp.now(f.io, .awake).toMilliseconds();
        if (sent.epoch == epoch and hash == sent.hash and now - sent.at_ms < heartbeat_ms) return;
        const reply = relay.call(arena, client, .{
            .method = .PUT,
            .url = try f.endpoint(arena, "/relay/launcher/state"),
            .token = token,
            .json = report,
        }) catch |err| {
            if (err == error.Canceled) return err;
            return;
        };
        switch (reply.status) {
            .ok => sent.* = .{ .hash = hash, .at_ms = now, .epoch = epoch },
            .unauthorized => f.signOutIf(epoch, f.look.t("sign_in_again")),
            else => {},
        }
    }

    /// 관문이 이 계정에 준 업데이트 창구를 엔진에 넘긴다. 다시 물어도 되는 실패면 거짓.
    fn fetchChannels(f: *Fleet, arena: std.mem.Allocator, client: *std.http.Client, token: []const u8, epoch: u64) !bool {
        const reply = relay.call(arena, client, .{ .url = try f.endpoint(arena, "/relay/launcher/channels"), .token = token }) catch |err| {
            if (err == error.Canceled) return err;
            return false;
        };
        switch (reply.status) {
            .ok => {},
            .unauthorized => {
                f.signOutIf(epoch, f.look.t("sign_in_again"));
                return false;
            },
            // 창구 길을 모르는 옛 관문 — 창구 앱만 잠근 채로 둔다.
            .not_found => return true,
            else => return false,
        }
        const Grant = struct { url: []const u8, token: []const u8 };
        const Body = struct { channels: std.json.ArrayHashMap(Grant) = .{} };
        const body = std.json.parseFromSliceLeaky(Body, arena, reply.body, .{ .ignore_unknown_fields = true }) catch return false;
        var list: std.ArrayList(engine.ChannelGrant) = .empty;
        var it = body.channels.map.iterator();
        while (it.next()) |entry| {
            if (!std.mem.startsWith(u8, entry.value_ptr.url, "https://")) continue;
            try list.append(arena, .{ .name = entry.key_ptr.*, .url = std.mem.trimEnd(u8, entry.value_ptr.url, "/"), .token = entry.value_ptr.token });
        }
        _ = f.eng.setChannels(list.items);
        return true;
    }

    fn setMessage(f: *Fleet, epoch: u64, text: []const u8) void {
        f.mutex.lockUncancelable(f.io);
        defer f.mutex.unlock(f.io);
        if (f.epoch == epoch) f.message.set(text);
    }

    // ── 받는 일꾼 ───────────────────────────────────────────────────────────────

    fn pollLoop(f: *Fleet) void {
        var client: std.http.Client = .{ .allocator = f.gpa, .io = f.io };
        defer client.deinit();
        var backoff_ms: i64 = 0;
        while (!f.stop.load(.acquire)) {
            const ok = f.pollOnce(&client) catch |err| switch (err) {
                error.Canceled => return,
                else => false,
            };
            backoff_ms = if (ok) 0 else @min(60_000, @max(2_000, backoff_ms * 2));
            if (backoff_ms > 0) f.io.sleep(.fromMilliseconds(backoff_ms), .awake) catch return;
        }
    }

    /// 거짓이면 잠시 쉬었다 다시 묻는다.
    fn pollOnce(f: *Fleet, client: *std.http.Client) !bool {
        var arena_state: std.heap.ArenaAllocator = .init(f.gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();

        f.mutex.lockUncancelable(f.io);
        const signed_in = f.state == .signed_in;
        const token = try arena.dupe(u8, f.token.get());
        const epoch = f.epoch;
        const rev = f.rev;
        f.mutex.unlock(f.io);
        if (!signed_in) {
            try f.io.sleep(.fromMilliseconds(500), .awake);
            return true;
        }

        const sync_url = if (rev) |r|
            try std.fmt.allocPrint(arena, "{s}/relay/launcher/sync?wait=25&rev={d}", .{ f.gateway, r })
        else
            try std.fmt.allocPrint(arena, "{s}/relay/launcher/sync?wait=0", .{f.gateway});
        const reply = try relay.call(arena, client, .{ .url = sync_url, .token = token, .within_ms = 40_000 });
        switch (reply.status) {
            .ok => {},
            .unauthorized, .forbidden => {
                f.signOutIf(epoch, f.look.t("sign_in_again"));
                return true;
            },
            // 관문이 아직 런처 길을 모르는 판이다.
            .not_found => {
                f.setMessage(epoch, f.look.t("gateway_old"));
                return false;
            },
            else => return false,
        }
        var parsed = try std.json.parseFromSlice(std.json.Value, f.gpa, reply.body, .{ .allocate = .alloc_always });
        var keep = false;
        defer if (!keep) parsed.deinit();
        const obj = switch (parsed.value) {
            .object => |o| o,
            else => return false,
        };

        var commands: [16]Outgoing = undefined;
        var n: usize = 0;
        if (obj.get("commands")) |cs| if (cs == .array) for (cs.array.items) |c| {
            if (c != .object or n == commands.len) continue;
            commands[n] = .{};
            if (stringField(c.object, "app")) |app| commands[n].app.set(app);
            n += 1;
        };

        f.mutex.lockUncancelable(f.io);
        if (f.epoch == epoch) {
            if (f.synced) |*old| old.deinit();
            f.synced = parsed;
            keep = true;
            f.rev = if (obj.get("rev")) |r| switch (r) {
                .integer => |i| @intCast(@max(0, i)),
                else => null,
            } else null;
            if (std.mem.eql(u8, f.message.get(), f.look.t("gateway_old"))) f.message.set("");
        }
        f.mutex.unlock(f.io);
        if (!keep) return true;

        for (commands[0..n]) |c| {
            if (c.app.len > 0) {
                f.eng.requestInstall(c.app.get()) catch {};
            } else _ = f.eng.requestInstallAll();
        }
        return true;
    }

    // ── 로그인 ──────────────────────────────────────────────────────────────────

    fn login(f: *Fleet, arena: std.mem.Allocator, client: *std.http.Client, provider: Provider) !void {
        const session = f.loginFlow(arena, client, provider) catch |err| {
            if (err == error.Canceled) return err;
            f.mutex.lockUncancelable(f.io);
            defer f.mutex.unlock(f.io);
            f.state = .signed_out;
            f.message.set(f.look.t(loginErrKey(err)));
            return;
        };
        f.saveSession(arena, session) catch {};
        f.mutex.lockUncancelable(f.io);
        defer f.mutex.unlock(f.io);
        f.applySessionLocked(session);
    }

    fn applySessionLocked(f: *Fleet, s: Session) void {
        f.state = .signed_in;
        f.epoch += 1;
        f.token.set(s.token);
        f.account.set(s.account);
        f.display.set(s.display_name orelse "");
        f.message.set("");
        f.rev = null;
    }

    fn loginFlow(f: *Fleet, arena: std.mem.Allocator, client: *std.http.Client, provider: Provider) !Session {
        var raw: [32]u8 = undefined;
        try f.io.randomSecure(&raw);
        var verifier_buf: [43]u8 = undefined;
        const verifier = b64.encode(&verifier_buf, &raw);
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(verifier, &digest, .{});
        var challenge_buf: [43]u8 = undefined;
        const challenge = b64.encode(&challenge_buf, &digest);
        var state_raw: [16]u8 = undefined;
        try f.io.randomSecure(&state_raw);
        var state_buf: [22]u8 = undefined;
        const state = b64.encode(&state_buf, &state_raw);

        const loopback = try Io.net.IpAddress.parse("127.0.0.1", 0);
        var server = try loopback.listen(f.io, .{});
        defer server.deinit(f.io);
        const redirect = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/oauth/callback", .{server.socket.address.getPort()});

        const start_body = try std.json.Stringify.valueAlloc(arena, .{
            .provider = @tagName(provider),
            .kind = "launcher",
            .machine_id = &f.machine_id,
            .label = try f.deviceLabel(arena),
            .code_challenge = challenge,
            .code_challenge_method = "S256",
            .redirect_uri = redirect,
            .state = state,
        }, .{});
        const started = try relay.call(arena, client, .{ .method = .POST, .url = try f.endpoint(arena, "/relay/oauth/start"), .json = start_body });
        if (started.status != .ok) return error.LoginUnavailable;
        const Started = struct { authorization_url: []const u8 };
        const s = try std.json.parseFromSliceLeaky(Started, arena, started.body, .{ .ignore_unknown_fields = true });
        // 관문 자신의 로그인 문이 아닌 곳으로는 브라우저를 보내지 않는다.
        const own = try f.endpoint(arena, "/relay/oauth/authorize/");
        if (!std.mem.startsWith(u8, s.authorization_url, own)) return error.LoginUnavailable;
        try platform.openUrl(f.gpa, f.io, s.authorization_url);

        var code: Text(512) = .{};
        const pages: Pages = .{ .done = try callbackPage(arena, f.look, true), .denied = try callbackPage(arena, f.look, false) };
        try f.awaitCallback(&server, state, &code, pages);

        const token_body = try std.json.Stringify.valueAlloc(arena, .{
            .code = code.get(),
            .code_verifier = verifier,
            .redirect_uri = redirect,
        }, .{});
        const done = try relay.call(arena, client, .{ .method = .POST, .url = try f.endpoint(arena, "/relay/oauth/token"), .json = token_body });
        const Done = struct {
            status: []const u8 = "",
            @"error": []const u8 = "",
            account: []const u8 = "",
            display_name: ?[]const u8 = null,
            device_id: []const u8 = "",
            token: []const u8 = "",
        };
        const d = std.json.parseFromSliceLeaky(Done, arena, done.body, .{ .ignore_unknown_fields = true }) catch return error.LoginFailed;
        if (std.mem.eql(u8, d.@"error", "account_not_linked") or std.mem.eql(u8, d.@"error", "signup_disabled")) return error.NotLinked;
        if (done.status != .ok or !std.mem.eql(u8, d.status, "complete") or d.token.len == 0) return error.LoginFailed;
        return .{ .gateway = f.gateway, .account = d.account, .display_name = d.display_name, .device_id = d.device_id, .token = d.token };
    }

    fn awaitCallback(f: *Fleet, server: *Io.net.Server, state: []const u8, code: *Text(512), pages: Pages) !void {
        const U = union(enum) {
            got: anyerror!void,
            stopped: anyerror!void,
        };
        var slots: [2]U = undefined;
        var sel: Io.Select(U) = .init(f.io, &slots);
        try sel.concurrent(.got, acceptCallback, .{ f.io, server, state, code, pages });
        sel.concurrent(.stopped, watchLogin, .{f}) catch |err| {
            sel.cancelDiscard();
            return err;
        };
        const first = sel.await() catch |err| {
            sel.cancelDiscard();
            return err;
        };
        sel.cancelDiscard();
        return switch (first) {
            .got => |r| r,
            .stopped => |r| r,
        };
    }

    /// 사람이 취소하거나 5분이 지나면 끝난다.
    fn watchLogin(f: *Fleet) anyerror!void {
        var waited: i64 = 0;
        while (waited < login_timeout_ms) : (waited += 300) {
            try f.io.sleep(.fromMilliseconds(300), .awake);
            if (f.stop.load(.acquire)) return error.Canceled;
            f.mutex.lockUncancelable(f.io);
            const cancel = f.login_cancel;
            f.mutex.unlock(f.io);
            if (cancel) return error.LoginCanceled;
        }
        return error.Timeout;
    }

    /// 관문 기기 목록에 보일 이름 — 「카사런처 · 기기 이름」.
    fn deviceLabel(f: *Fleet, arena: std.mem.Allocator) ![]const u8 {
        var buf: [200]u8 = undefined;
        return arena.dupe(u8, f.look.f(&buf, "device_label", &.{ f.look.t("name"), f.device_name }));
    }

    fn endpoint(f: *Fleet, arena: std.mem.Allocator, route: []const u8) ![]u8 {
        return std.fmt.allocPrint(arena, "{s}{s}", .{ f.gateway, route });
    }

    // ── 저장 ────────────────────────────────────────────────────────────────────

    fn filePath(f: *Fleet, buf: []u8, name: []const u8) ![]const u8 {
        return std.fmt.bufPrint(buf, "{s}{c}{s}", .{ f.config_dir, std.fs.path.sep, name });
    }

    /// 로그아웃해도 남는 이 설치의 id — 관문이 같은 기계의 옛 런처 토큰을 이것으로 갈아 끼운다.
    fn loadMachineId(f: *Fleet) !void {
        var buf: [1024]u8 = undefined;
        const p = try f.filePath(&buf, "install-id");
        var read: [64]u8 = undefined;
        if (Io.Dir.cwd().readFile(f.io, p, &read)) |got| {
            const t = std.mem.trim(u8, got, " \r\n");
            if (t.len == 32 and isHex(t)) {
                @memcpy(&f.machine_id, t);
                return;
            }
        } else |_| {}
        var raw: [16]u8 = undefined;
        try f.io.randomSecure(&raw);
        f.machine_id = std.fmt.bytesToHex(raw, .lower);
        try platform.writePrivate(f.io, p, &f.machine_id);
    }

    fn loadSession(f: *Fleet) void {
        var buf: [1024]u8 = undefined;
        const p = f.filePath(&buf, "account.json") catch return;
        var arena_state: std.heap.ArenaAllocator = .init(f.gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const text = Io.Dir.cwd().readFileAlloc(f.io, p, arena, .limited(16 * 1024)) catch return;
        const s = std.json.parseFromSliceLeaky(Session, arena, text, .{ .ignore_unknown_fields = true }) catch return;
        // 다른 관문에서 받은 토큰은 이 관문에 보내지 않는다.
        if (!std.mem.eql(u8, s.gateway, f.gateway) or s.token.len == 0) return;
        f.applySessionLocked(s);
    }

    fn saveSession(f: *Fleet, arena: std.mem.Allocator, s: Session) !void {
        var buf: [1024]u8 = undefined;
        const p = try f.filePath(&buf, "account.json");
        try platform.writePrivate(f.io, p, try std.json.Stringify.valueAlloc(arena, s, .{}));
    }

    fn removeSession(f: *Fleet) void {
        var buf: [1024]u8 = undefined;
        const p = f.filePath(&buf, "account.json") catch return;
        Io.Dir.cwd().deleteFile(f.io, p) catch {};
    }
};

fn isHex(s: []const u8) bool {
    for (s) |c| if (!std.ascii.isHex(c)) return false;
    return true;
}

const Pages = struct { done: []const u8, denied: []const u8 };

/// 브라우저가 돌아오는 127.0.0.1 한 곳. 자기 `state` 를 싣지 않은 방문(파비콘·남의 요청)은 404 로 넘기고 계속 기다린다.
fn acceptCallback(io: Io, server: *Io.net.Server, state: []const u8, code: *Text(512), pages: Pages) anyerror!void {
    while (true) {
        const stream = try server.accept(io);
        defer stream.close(io);
        var rbuf: [8192]u8 = undefined;
        var reader = stream.reader(io, &rbuf);
        const first = (reader.interface.takeDelimiter('\n') catch continue) orelse continue;
        var line_buf: [4096]u8 = undefined;
        if (first.len > line_buf.len) continue;
        @memcpy(line_buf[0..first.len], first);
        const line = std.mem.trimEnd(u8, line_buf[0..first.len], "\r");
        // 머리를 끝까지 읽고 답한다 — 안 읽은 채 닫으면 브라우저가 답 대신 연결 끊김을 본다.
        while (reader.interface.takeDelimiter('\n') catch null) |h| {
            if (std.mem.trim(u8, h, "\r").len == 0) break;
        }
        var wbuf: [4096]u8 = undefined;
        var writer = stream.writer(io, &wbuf);
        const outcome = parseCallback(line, state, code);
        const page = switch (outcome) {
            .ignored => "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
            .code => pages.done,
            .denied => pages.denied,
        };
        writer.interface.writeAll(page) catch {};
        writer.interface.flush() catch {};
        switch (outcome) {
            .ignored => continue,
            .code => return,
            .denied => return error.AccessDenied,
        }
    }
}

const page_template = @embedFile("callback.html");

/// 판 머리와 같은 런처 그림을 페이지에 박는다 — 127.0.0.1 한 번 답하고 닫는 자리라 그림 파일을 따로 줄 길이 없다.
fn mark_png_base64(arena: std.mem.Allocator) ![]const u8 {
    const png = @embedFile("launcher-icon-128.png");
    const enc = std.base64.standard.Encoder;
    const out = try arena.alloc(u8, enc.calcSize(png.len));
    return enc.encode(out, png);
}

/// 로그인 끝 페이지(HTTP 응답 통째) — 이름·색·문구는 브랜드에서, 표식은 화면의 머리 표식과 같은 그림.
fn callbackPage(arena: std.mem.Allocator, look: brand.Brand, done: bool) ![]const u8 {
    const c = look.colors;
    const fills = [_][2][]const u8{
        .{ "%lang%", @tagName(look.lang) },
        .{ "%name%", look.t("name") },                 .{ "%account%", look.t("account") },
        .{ "%title%", look.t(if (done) "done_title" else "denied_title") },
        .{ "%body%", look.t(if (done) "done_body" else "denied_body") },
        .{ "%badge%", if (done) "ok" else "no" },
        .{ "%bg0%", c.background[0] },                 .{ "%bg1%", c.background[1] },
        .{ "%card0%", c.card[0] },                     .{ "%card1%", c.card[1] },
        .{ "%text0%", c.text[0] },                     .{ "%text1%", c.text[1] },
        .{ "%sub0%", c.subtext[0] },                   .{ "%sub1%", c.subtext[1] },
        .{ "%accent0%", c.accent[0] },                 .{ "%accent1%", c.accent[1] },
        .{ "%good0%", c.good[0] },                     .{ "%good1%", c.good[1] },
        .{ "%warn0%", c.warn[0] },                     .{ "%warn1%", c.warn[1] },
        .{ "%markbottom%", c.mark_bottom[0] },
        .{ "%markimg%", try mark_png_base64(arena) },
    };
    var html: []const u8 = page_template;
    for (fills) |pair| html = try std.mem.replaceOwned(u8, arena, html, pair[0], try escapeHtml(arena, pair[1]));
    return std.fmt.allocPrint(arena, "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {d}\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n{s}", .{ html.len, html });
}

fn escapeHtml(arena: std.mem.Allocator, text: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (text) |ch| switch (ch) {
        '<' => try out.appendSlice(arena, "&lt;"),
        '>' => try out.appendSlice(arena, "&gt;"),
        '&' => try out.appendSlice(arena, "&amp;"),
        '"' => try out.appendSlice(arena, "&quot;"),
        else => try out.append(arena, ch),
    };
    return out.items;
}

const Callback = enum { ignored, code, denied };

fn parseCallback(line: []const u8, state: []const u8, code: *Text(512)) Callback {
    var parts = std.mem.tokenizeScalar(u8, line, ' ');
    if (!std.mem.eql(u8, parts.next() orelse return .ignored, "GET")) return .ignored;
    const target = parts.next() orelse return .ignored;
    const q = std.mem.indexOfScalar(u8, target, '?') orelse return .ignored;
    if (!std.mem.eql(u8, target[0..q], "/oauth/callback")) return .ignored;
    var got_state = false;
    var got_code: ?[]const u8 = null;
    var denied = false;
    var buf: [1024]u8 = undefined;
    var pairs = std.mem.tokenizeScalar(u8, target[q + 1 ..], '&');
    while (pairs.next()) |pair| {
        const eq = std.mem.indexOfScalar(u8, pair, '=') orelse continue;
        const key = pair[0..eq];
        const raw = pair[eq + 1 ..];
        if (raw.len > buf.len) return .ignored;
        @memcpy(buf[0..raw.len], raw);
        const value = std.Uri.percentDecodeInPlace(buf[0..raw.len]);
        if (std.mem.eql(u8, key, "state")) {
            got_state = std.mem.eql(u8, value, state);
        } else if (std.mem.eql(u8, key, "code")) {
            if (value.len == 0 or value.len > 512) return .ignored;
            code.set(value);
            got_code = code.get();
        } else if (std.mem.eql(u8, key, "error")) denied = true;
    }
    if (!got_state) return .ignored;
    if (denied) return .denied;
    return if (got_code != null) .code else .ignored;
}

fn boolField(obj: std.json.ObjectMap, key: []const u8) bool {
    return switch (obj.get(key) orelse return false) {
        .bool => |b| b,
        else => false,
    };
}

fn stringField(obj: std.json.ObjectMap, key: []const u8) ?[]const u8 {
    return switch (obj.get(key) orelse return null) {
        .string => |s| s,
        else => null,
    };
}

fn pendingUpdates(device: std.json.ObjectMap) usize {
    const apps = switch (device.get("apps") orelse return 0) {
        .array => |a| a.items,
        else => return 0,
    };
    var n: usize = 0;
    for (apps) |a| {
        if (a != .object) continue;
        const status = stringField(a.object, "status") orelse continue;
        const phase = stringField(a.object, "phase") orelse "idle";
        if (std.mem.eql(u8, status, "update_available") and std.mem.eql(u8, phase, "idle")) n += 1;
    }
    return n;
}

fn loginErrKey(err: anyerror) []const u8 {
    return switch (err) {
        error.LoginCanceled => "",
        error.AccessDenied => "login_canceled",
        error.Timeout => "login_timeout",
        error.NotLinked => "not_linked",
        error.LoginUnavailable => "login_unavailable",
        else => "login_failed",
    };
}

test "callback keeps only its own state" {
    var code: Text(512) = .{};
    try std.testing.expectEqual(Callback.ignored, parseCallback("GET /favicon.ico HTTP/1.1", "s1", &code));
    try std.testing.expectEqual(Callback.ignored, parseCallback("GET /oauth/callback?code=abc&state=other HTTP/1.1", "s1", &code));
    try std.testing.expectEqual(Callback.code, parseCallback("GET /oauth/callback?code=a%2Db&state=s1 HTTP/1.1", "s1", &code));
    try std.testing.expectEqualStrings("a-b", code.get());
    try std.testing.expectEqual(Callback.denied, parseCallback("GET /oauth/callback?error=access_denied&state=s1 HTTP/1.1", "s1", &code));
    try std.testing.expectEqual(Callback.ignored, parseCallback("POST /oauth/callback?code=x&state=s1 HTTP/1.1", "s1", &code));
}

test "login result page fills every brand slot" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const look = try brand.parse(a, .en);
    for ([_]bool{ true, false }) |done| {
        const page = try callbackPage(a, look, done);
        try std.testing.expect(std.mem.startsWith(u8, page, "HTTP/1.1 200 OK\r\n"));
        var slots = std.mem.tokenizeAny(u8, page, " ;:{}()<>\"'\n");
        while (slots.next()) |word| if (word.len > 2 and word[0] == '%' and word[word.len - 1] == '%') {
            std.debug.print("빈 자리 {s}\n", .{word});
            return error.UnfilledSlot;
        };
        try std.testing.expect(std.mem.indexOf(u8, page, look.t(if (done) "done_title" else "denied_title")) != null);
    }
}
