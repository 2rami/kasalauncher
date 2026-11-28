//! 브랜드 — 색과 화면 글 한 벌(`brand/brand.json`). 맥 화면은 `kl_brand_json` 으로 원문을 받아 읽고, 엔진·Windows 화면·
//! 브라우저 로그인 완료 페이지는 여기서 읽는다. 색은 `[밝은 판, 어두운 판]`, 글은 `text.ko`·`text.en`.
const std = @import("std");

pub const json = @embedFile("brand.json");
pub const schema = "kasalauncher-brand/2";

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

pub const Lang = enum { ko, en };

const Table = std.json.ArrayHashMap([]const u8);

pub const Brand = struct {
    schema: []const u8,
    colors: Colors,
    text: struct { ko: Table, en: Table },
    lang: Lang = .ko,

    /// 그 말의 글. 영어 표에 없으면 한국어, 그것도 없으면 열쇠 그대로 — 빈칸 대신 무엇이 빠졌는지 보이게.
    pub fn t(b: *const Brand, key: []const u8) []const u8 {
        const table = switch (b.lang) {
            .ko => &b.text.ko,
            .en => &b.text.en,
        };
        return table.map.get(key) orelse b.text.ko.map.get(key) orelse key;
    }

    /// `{0}`·`{1}` 자리에 값을 넣는다. `buf` 가 모자라면 잘린 글.
    pub fn f(b: *const Brand, buf: []u8, key: []const u8, args: []const []const u8) []const u8 {
        return fill(buf, b.t(key), args);
    }
};

pub fn parse(arena: std.mem.Allocator, lang: Lang) !Brand {
    var b = try std.json.parseFromSliceLeaky(Brand, arena, json, .{ .ignore_unknown_fields = true });
    if (!std.mem.eql(u8, b.schema, schema)) return error.UnknownBrandSchema;
    inline for (@typeInfo(Colors).@"struct".field_names) |name| for (@field(b.colors, name)) |hex| {
        _ = try argb(hex);
    };
    b.lang = lang;
    return b;
}

/// 언어 고르기 — `ko` 로 시작하면 한국어, 그 밖은 영어. 비었으면 한국어.
pub fn detect(hint: ?[]const u8) Lang {
    const h = hint orelse return .ko;
    if (h.len == 0) return .ko;
    return if (std.ascii.startsWithIgnoreCase(h, "ko")) .ko else .en;
}

pub fn fill(buf: []u8, template: []const u8, args: []const []const u8) []const u8 {
    var out: usize = 0;
    var i: usize = 0;
    while (i < template.len and out < buf.len) {
        if (template[i] == '{' and i + 2 < template.len and template[i + 2] == '}' and std.ascii.isDigit(template[i + 1])) {
            const n = template[i + 1] - '0';
            if (n < args.len) {
                const v = args[n];
                const take = @min(v.len, buf.len - out);
                @memcpy(buf[out..][0..take], v[0..take]);
                out += take;
            }
            i += 3;
            continue;
        }
        buf[out] = template[i];
        out += 1;
        i += 1;
    }
    return buf[0..out];
}

/// `#RRGGBB` → `0xFFRRGGBB`(GDI+ 의 ARGB).
pub fn argb(hex: []const u8) !u32 {
    if (hex.len != 7 or hex[0] != '#') return error.BadColor;
    return 0xFF000000 | try std.fmt.parseInt(u32, hex[1..], 16);
}

test "both languages carry every key and fill their slots" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const ko = try parse(arena.allocator(), .ko);
    const en = try parse(arena.allocator(), .en);
    try std.testing.expectEqual(ko.text.ko.map.count(), ko.text.en.map.count());
    for (ko.text.ko.map.keys()) |key| try std.testing.expect(ko.text.en.map.get(key) != null);
    var buf: [128]u8 = undefined;
    try std.testing.expectEqualStrings("업데이트 3개 · 다른 기기 2개", ko.f(&buf, "summary_both", &.{ "3", "2" }));
    try std.testing.expectEqualStrings("3 updates · 2 on other devices", en.f(&buf, "summary_both", &.{ "3", "2" }));
    try std.testing.expectEqual(Lang.ko, detect("ko-KR"));
    try std.testing.expectEqual(Lang.en, detect("en_US.UTF-8"));
    try std.testing.expectEqual(@as(u32, 0xFF2F6FD4), try argb(ko.colors.accent[0]));
}
