//! 카사텀의 백그라운드 — 카사텀은 셸을 앱 밖의 프로세스(카사텀 `app/kasaterm/src/pty_holder.rs`)에 맡겨, 앱을 꺼도 셸이
//! 계속 돈다. 런처가 도는 동안 카사텀은 제 아이콘을 내리므로, 셸이 몇 개 도는지는 런처가 그 프로세스에 직접 물어 보여 준다.
//! 앱이 꺼져 있을 때도 알아야 해서 앱에는 묻지 않는다.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const relay = @import("relay.zig");

const sessions = ".config/kasaterm/sessions";
const question = "{\"id\":1,\"method\":\"list\",\"params\":{}}\n";
/// 셸마다 이어받기 기록이 실려 온다 — 수십 칸이 돌아도 넉넉하게.
const max_reply = 4 * 1024 * 1024;
const within_ms = 2_000;

/// 앱을 꺼도 도는 셸들의 이름(`held-…`, 카사텀 `session.json` 의 `held` 와 같다). 쥐는 프로세스가 없거나 답이 없으면 null.
pub fn shells(arena: std.mem.Allocator, io: Io, home: []const u8) ?[]const []const u8 {
    return alive(arena, ask(arena, io, home) catch return null);
}

fn alive(arena: std.mem.Allocator, reply: []const u8) ?[]const []const u8 {
    const Reply = struct { result: []const struct { id: []const u8, alive: bool = true } };
    const parsed = std.json.parseFromSliceLeaky(Reply, arena, reply, .{ .ignore_unknown_fields = true }) catch return null;
    var ids: std.ArrayList([]const u8) = .empty;
    for (parsed.result) |row| if (row.alive) ids.append(arena, arena.dupe(u8, row.id) catch return null) catch return null;
    return ids.items;
}

fn ask(arena: std.mem.Allocator, io: Io, home: []const u8) ![]const u8 {
    if (builtin.os.tag == .windows) return askPipe(arena, io, home);
    const U = union(enum) {
        done: anyerror![]const u8,
        late: Io.Cancelable!void,
    };
    var slots: [2]U = undefined;
    var sel: Io.Select(U) = .init(io, &slots);
    defer sel.cancelDiscard();
    try sel.concurrent(.done, askSocket, .{ arena, io, home });
    try sel.concurrent(.late, Io.sleep, .{ io, Io.Duration.fromMilliseconds(within_ms), .awake });
    return switch (try sel.await()) {
        .done => |reply| reply,
        .late => error.Timeout,
    };
}

fn askSocket(arena: std.mem.Allocator, io: Io, home: []const u8) anyerror![]const u8 {
    const path = try std.fmt.allocPrint(arena, "{s}/{s}/pty-holder.sock", .{ home, sessions });
    const address = try Io.net.UnixAddress.init(path);
    const stream = try address.connect(io);
    defer stream.close(io);
    var out_buf: [128]u8 = undefined;
    var out = stream.writer(io, &out_buf);
    try out.interface.writeAll(question);
    try out.interface.flush();
    const in_buf = try arena.alloc(u8, 64 * 1024);
    var in = stream.reader(io, in_buf);
    var line: Io.Writer.Allocating = .init(arena);
    _ = try in.interface.streamDelimiterLimit(&line.writer, '\n', .limited(max_reply));
    return line.written();
}

/// 쥐는 프로세스의 파이프 이름은 세션 폴더마다 다르다(카사텀 `pty_holder/conn.rs` `dir_key`) — 소문자 경로의 FNV-1a 64비트.
fn pipeName(buf: []u8, home: []const u8) ![]const u8 {
    var hash: u64 = 0xcbf2_9ce4_8422_2325;
    for ([_][]const u8{ home, "\\", sessions }) |part| for (part) |c| {
        hash ^= if (c == '/') '\\' else std.ascii.toLower(c);
        hash *%= 0x0000_0100_0000_01b3;
    };
    return std.fmt.bufPrint(buf, "\\\\.\\pipe\\kasaterm-pty-holder-{x:0>16}", .{hash});
}

fn askPipe(arena: std.mem.Allocator, io: Io, home: []const u8) ![]const u8 {
    const w = @import("w32.zig");
    var name_buf: [96]u8 = undefined;
    var wide: [96]u16 = undefined;
    const n = try std.unicode.utf8ToUtf16Le(wide[0 .. wide.len - 1], try pipeName(&name_buf, home));
    wide[n] = 0;
    const handle = w.CreateFileW(wide[0..n :0], w.GENERIC_READ | w.GENERIC_WRITE, 0, null, w.OPEN_EXISTING, w.SECURITY_SQOS_PRESENT | w.SECURITY_IDENTIFICATION, null);
    if (handle == w.INVALID_HANDLE_VALUE) return error.NotRunning;
    defer _ = w.CloseHandle(handle);
    var moved: u32 = 0;
    if (w.WriteFile(handle, question.ptr, question.len, &moved, null) == 0 or moved != question.len) return error.WriteFailed;
    var reply: std.ArrayList(u8) = .empty;
    var waited: i64 = 0;
    // 온 만큼만 읽는다 — 상대가 멈췄을 때 읽기에 매달리면 런처를 끌 수 없다.
    while (waited < within_ms) {
        var ready: u32 = 0;
        if (w.PeekNamedPipe(handle, null, 0, null, &ready, null) == 0) return error.Closed;
        if (ready == 0) {
            try io.sleep(.fromMilliseconds(20), .awake);
            waited += 20;
            continue;
        }
        if (reply.items.len + ready > max_reply) return error.TooLong;
        const into = try reply.addManyAsSlice(arena, ready);
        var got: u32 = 0;
        if (w.ReadFile(handle, into.ptr, ready, &got, null) == 0) return error.Closed;
        reply.shrinkRetainingCapacity(reply.items.len - ready + got);
        if (std.mem.endsWith(u8, reply.items, "\n")) return reply.items;
    }
    return error.Timeout;
}

/// 도는 카사텀에 설정 창을 열게 한다. 이 기기 안에서만 듣는 카사텀의 창구라 열쇠가 없다.
pub fn openSettings(gpa: std.mem.Allocator, io: Io, home: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const path = try std.fmt.allocPrint(arena, "{s}/.config/kasaterm/mcp_port", .{home});
    const text = try Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(16));
    const port = try std.fmt.parseUnsigned(u16, std.mem.trim(u8, text, " \r\n"), 10);
    var client: std.http.Client = .{ .allocator = gpa, .io = io };
    defer client.deinit();
    const reply = try relay.call(arena, &client, .{
        .method = .POST,
        .url = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/settings/action", .{port}),
        .json = "{\"action\":\"open-settings\"}",
        .within_ms = 5_000,
    });
    if (reply.status != .ok) return error.Refused;
}

test "도는 셸만 고른다" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const ids = alive(a,
        \\{"id":1,"result":[{"id":"a","alive":true,"size":[80,24]},{"id":"b","alive":false},{"id":"c","alive":true}]}
    ).?;
    try std.testing.expectEqual(2, ids.len);
    try std.testing.expectEqualStrings("c", ids[1]);
    try std.testing.expectEqual(0, alive(a, "{\"id\":1,\"result\":[]}").?.len);
    try std.testing.expect(alive(a, "{\"id\":1,\"error\":\"unknown method\"}") == null);
    try std.testing.expect(alive(a, "") == null);
}

test "파이프 이름은 카사텀과 같은 규칙이다" {
    var buf: [96]u8 = undefined;
    try std.testing.expectEqualStrings("\\\\.\\pipe\\kasaterm-pty-holder-fcc45ebb4345c926", try pipeName(&buf, "C:\\Users\\2rami"));
}

test "쥐는 프로세스가 없으면 모름이다" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expect(shells(arena.allocator(), std.testing.io, "/nonexistent") == null);
}
