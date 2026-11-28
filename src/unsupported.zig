const std = @import("std");
const Io = std.Io;
const platform = @import("platform.zig");

pub const Installed = struct { dir: []const u8, version: []const u8 };

pub fn findInstalled(_: std.mem.Allocator, _: Io, _: []const []const u8, _: platform.Spec) ?Installed {
    return null;
}

pub fn isRunning(_: std.mem.Allocator, _: Io, _: []const u8) bool {
    return false;
}

pub fn openUrl(_: std.mem.Allocator, _: Io, _: []const u8) !void {
    return error.UnsupportedPlatform;
}

pub fn deviceName(_: std.mem.Allocator, _: Io) []const u8 {
    return "기기";
}

pub fn install(_: std.mem.Allocator, _: Io, _: platform.Spec, _: platform.Target) !void {
    return error.UnsupportedPlatform;
}

pub fn updateConfigPath(_: []u8, _: []const u8, _: platform.Spec) ![]const u8 {
    return error.UnsupportedPlatform;
}

pub fn askSelfUpdate(_: std.mem.Allocator, _: Io, _: []const u8, _: []const u8, _: platform.Spec) !void {
    return error.UnsupportedPlatform;
}
