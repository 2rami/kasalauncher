const std = @import("std");
const Io = std.Io;

pub const Installed = struct { dir: []const u8, version: []const u8 };

pub fn findInstalled(_: std.mem.Allocator, _: Io, _: []const []const u8, _: []const u8) ?Installed {
    return null;
}

pub fn isRunning(_: std.mem.Allocator, _: Io, _: []const u8) bool {
    return false;
}

pub fn install(_: std.mem.Allocator, _: Io, _: []const u8, _: []const u8, _: []const u8, _: []const u8) !void {
    return error.UnsupportedPlatform;
}
