//! 브랜드 — 이름·색·문구 한 벌(`brand/brand.json`). 맥 화면은 `kl_brand_json` 으로 원문을 받아 읽고, Windows 화면과 브라우저
//! 로그인 완료 페이지는 여기서 읽는다. 색은 `[밝은 판, 어두운 판]`.
const std = @import("std");

pub const json = @embedFile("brand.json");
pub const schema = "kasalauncher-brand/1";

pub const Pair = [2][]const u8;

pub const Colors = struct {
    accent: Pair,
    accent_hover: Pair,
    text: Pair,
    subtext: Pair,
    background: Pair,
    card: Pair,
    card_hover: Pair,
    button: Pair,
    good: Pair,
    warn: Pair,
    mark_top: Pair,
    mark_bottom: Pair,
};

pub const Copy = struct {
    signin_title: []const u8,
    signin_body: []const u8,
    signin_google: []const u8,
    signin_github: []const u8,
    signing_in: []const u8,
    done_title: []const u8,
    done_body: []const u8,
    denied_title: []const u8,
    denied_body: []const u8,
};

pub const Brand = struct {
    schema: []const u8,
    name: []const u8,
    account: []const u8,
    colors: Colors,
    copy: Copy,
};

pub fn parse(arena: std.mem.Allocator) !Brand {
    const b = try std.json.parseFromSliceLeaky(Brand, arena, json, .{ .ignore_unknown_fields = true });
    if (!std.mem.eql(u8, b.schema, schema)) return error.UnknownBrandSchema;
    inline for (@typeInfo(Colors).@"struct".field_names) |name| for (@field(b.colors, name)) |hex| {
        _ = try argb(hex);
    };
    return b;
}

/// `#RRGGBB` → `0xFFRRGGBB`(GDI+ 의 ARGB).
pub fn argb(hex: []const u8) !u32 {
    if (hex.len != 7 or hex[0] != '#') return error.BadColor;
    return 0xFF000000 | try std.fmt.parseInt(u32, hex[1..], 16);
}

test "embedded brand parses and every color is #RRGGBB" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const b = try parse(arena.allocator());
    try std.testing.expectEqual(@as(u32, 0xFF2F6FD4), try argb(b.colors.accent[0]));
    try std.testing.expectError(error.BadColor, argb("2F6FD4"));
}
