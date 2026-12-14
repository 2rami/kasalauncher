//! 런처와 앱이 함께 읽는 채널 선택. 설치 직전 확인과 쓰기는 같은 잠금으로 직렬화한다.
const std = @import("std");
const Io = std.Io;
const ReleaseChannel = @import("catalog.zig").ReleaseChannel;

const file_name = "channels.json";
const Map = std.json.ArrayHashMap(ReleaseChannel);

pub fn read(arena: std.mem.Allocator, io: Io, config_dir: []const u8) !Map {
    const path = try std.fs.path.join(arena, &.{ config_dir, file_name });
    const bytes = Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(64 * 1024)) catch |err| switch (err) {
        error.FileNotFound => return .{},
        else => return err,
    };
    return std.json.parseFromSliceLeaky(Map, arena, bytes, .{});
}

pub fn acquire(io: Io, config_dir: []const u8, app_id: ?[]const u8) !Io.File {
    var name_buf: [64]u8 = undefined;
    const name = if (app_id) |id| try std.fmt.bufPrint(&name_buf, "channel-{s}.lock", .{id}) else "channels.lock";
    const dir = try Io.Dir.cwd().createDirPathOpen(io, config_dir, .{});
    defer dir.close(io);
    return dir.createFile(io, name, .{
        .truncate = false,
        .lock = .exclusive,
        .lock_nonblocking = app_id != null,
    });
}

pub fn write(arena: std.mem.Allocator, io: Io, config_dir: []const u8, choices: Map) !void {
    const dir = try Io.Dir.cwd().openDir(io, config_dir, .{});
    defer dir.close(io);
    const bytes = try std.json.Stringify.valueAlloc(arena, choices, .{});
    var file = try dir.createFileAtomic(io, file_name, .{ .replace = true });
    defer file.deinit(io);
    try file.file.writeStreamingAll(io, bytes);
    try file.replace(io);
}
