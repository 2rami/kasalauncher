//! 앱별 업데이트 매니페스트. payload 원본 바이트가 서명 대상이다.
const std = @import("std");
const builtin = @import("builtin");
const catalog = @import("catalog.zig");
const github = @import("github.zig");
const relay = @import("relay.zig");

const Ed25519 = std.crypto.sign.Ed25519;
const base64 = std.base64.standard;
const max_envelope = 64 * 1024;

pub const platform_key: ?[]const u8 = switch (builtin.os.tag) {
    .macos => if (builtin.cpu.arch == .aarch64) "darwin-arm64" else null,
    .windows => if (builtin.cpu.arch == .x86_64) "windows-amd64" else null,
    else => null,
};

const Envelope = struct {
    key_id: WireString,
    payload: WireString,
    signature: WireString,
};

const WireString = struct {
    value: []const u8,

    pub fn jsonParse(arena: std.mem.Allocator, source: anytype, options: std.json.ParseOptions) !WireString {
        const token = try source.nextAllocMax(arena, .alloc_if_needed, options.max_value_len.?);
        return switch (token) {
            .string, .allocated_string => |s| .{ .value = s },
            else => error.UnexpectedToken,
        };
    }
};

const Artifact = struct {
    version: []const u8,
    revision: []const u8,
    published_at: []const u8,
    file: []const u8,
    url: []const u8,
    size: ByteCount,
    sha256: []const u8,
    minimum_os: []const u8,
    sparkle_ed25519: ?[]const u8 = null,
};

const ByteCount = struct {
    value: u64,

    pub fn jsonParse(arena: std.mem.Allocator, source: anytype, options: std.json.ParseOptions) !ByteCount {
        const token = try source.nextAllocMax(arena, .alloc_if_needed, options.max_value_len.?);
        const number = switch (token) {
            .number, .allocated_number => |n| n,
            else => return error.UnexpectedToken,
        };
        if (!digits(number)) return error.InvalidNumber;
        return .{ .value = try std.fmt.parseUnsigned(u64, number, 10) };
    }
};

const Payload = struct {
    schema: []const u8,
    app: []const u8,
    channel: catalog.ReleaseChannel,
    artifacts: struct {
        @"darwin-arm64": ?Artifact = null,
        @"windows-amd64": ?Artifact = null,
    },
};

const Trust = struct {
    /// 열쇠를 바꾸면 주소도 새로 판다. 예전 주소는 예전 런처를 위해 마지막 목록에 멈춰 있다.
    path: []const u8,
    key_id: []const u8,
    public_key: [32]u8,
    require_sparkle: bool = false,
};

fn decodeKey(comptime encoded: []const u8) [32]u8 {
    var key: [32]u8 = undefined;
    base64.Decoder.decode(&key, encoded) catch unreachable;
    return key;
}

fn trustedKey(app_id: []const u8) !Trust {
    if (std.mem.eql(u8, app_id, "kasaterm")) return .{
        .path = "kasaterm/v2",
        .key_id = "kasaterm-v2",
        .public_key = comptime decodeKey("+sI4SafNEDZ5uEd/MX1w816hZUK1Ldze7Bhfnx0uiYI="),
        .require_sparkle = true,
    };
    return error.ManifestKeyUnavailable;
}

pub const Verified = struct {
    latest: github.Latest,
    minimum_os: []const u8,
    sparkle_ed25519: ?[64]u8,

    pub fn assetVerifier(m: Verified, app_id: []const u8) !?Ed25519.Verifier {
        const signature = m.sparkle_ed25519 orelse return null;
        if (!std.mem.eql(u8, app_id, "kasaterm")) return error.ManifestKeyUnavailable;
        const bytes = comptime decodeKey("fAsuzPdlDwfTuNd+tzsWbwpO3w7fOfN0aqtZsc3+Sb8=");
        const key = Ed25519.PublicKey.fromBytes(bytes) catch return error.AssetSignatureInvalid;
        return Ed25519.Signature.fromBytes(signature).verifier(key) catch return error.AssetSignatureInvalid;
    }
};

pub fn fetchLatest(arena: std.mem.Allocator, client: *std.http.Client, app: catalog.App, selected: catalog.ReleaseChannel) !Verified {
    const target = platform_key orelse return error.UnsupportedPlatform;
    const trust = try trustedKey(app.id);
    const url = try std.fmt.allocPrint(arena, "https://update.kasa.page/{s}/{s}.json", .{ trust.path, @tagName(selected) });
    const reply = try relay.call(arena, client, .{ .url = url, .max_body = max_envelope, .redirects = .not_allowed });
    switch (reply.status) {
        .ok => {},
        .not_found => return error.NotPublished,
        else => return error.BadStatus,
    }
    return verify(arena, reply.body, trust, app, selected, target);
}

fn verify(arena: std.mem.Allocator, wire: []const u8, trust: Trust, app: catalog.App, selected: catalog.ReleaseChannel, target: []const u8) !Verified {
    if (wire.len > max_envelope or !std.unicode.utf8ValidateSlice(wire)) return error.BadManifest;
    const env = std.json.parseFromSliceLeaky(Envelope, arena, wire, .{}) catch return error.BadManifest;
    if (!std.mem.eql(u8, env.key_id.value, trust.key_id)) return error.ManifestSignatureInvalid;
    const sig = decodeSignature(env.signature.value) catch return error.ManifestSignatureInvalid;
    const raw = try arena.alloc(u8, base64.Decoder.calcSizeForSlice(env.payload.value) catch return error.BadManifest);
    base64.Decoder.decode(raw, env.payload.value) catch return error.BadManifest;
    const key = Ed25519.PublicKey.fromBytes(trust.public_key) catch return error.ManifestSignatureInvalid;
    Ed25519.Signature.fromBytes(sig).verifyStrict(raw, key) catch return error.ManifestSignatureInvalid;
    if (!std.unicode.utf8ValidateSlice(raw)) return error.BadManifest;

    const p = std.json.parseFromSliceLeaky(Payload, arena, raw, .{}) catch return error.BadManifest;
    if (!std.mem.eql(u8, p.schema, "kasa-update/1") or !std.mem.eql(u8, p.app, app.id) or p.channel != selected) return error.BadManifest;

    if (p.artifacts.@"darwin-arm64") |a| try validateArtifact(a, trust.require_sparkle, if (app.macos) |m| m.asset else null);
    if (p.artifacts.@"windows-amd64") |a| try validateArtifact(a, trust.require_sparkle, if (app.windows) |w| w.asset else null);
    const artifact = (if (std.mem.eql(u8, target, "darwin-arm64")) p.artifacts.@"darwin-arm64" else p.artifacts.@"windows-amd64") orelse return error.NotPublished;

    return .{
        .latest = .{ .version = artifact.version, .asset = .{
            .name = artifact.file,
            .size = artifact.size.value,
            .digest = try std.fmt.allocPrint(arena, "sha256:{s}", .{artifact.sha256}),
            .browser_download_url = artifact.url,
        } },
        .minimum_os = artifact.minimum_os,
        .sparkle_ed25519 = if (artifact.sparkle_ed25519) |encoded| try decodeSignature(encoded) else null,
    };
}

fn validateArtifact(a: Artifact, require_sparkle: bool, pattern: ?[]const u8) !void {
    if (!validVersion(a.version) or
        !hex(a.revision, 40, false) or !utcTimestamp(a.published_at) or
        a.size.value == 0 or !hex(a.sha256, 64, true) or !numericVersion(a.minimum_os) or
        !safeFile(a.file) or a.url.len > 1024) return error.BadManifest;
    _ = httpsUri(a.url) catch return error.BadManifest;
    if (pattern) |glob| if (!catalog.globMatch(glob, a.file)) return error.BadManifest;
    if (a.sparkle_ed25519) |sig| {
        _ = decodeSignature(sig) catch return error.BadManifest;
    } else if (require_sparkle) return error.BadManifest;
}

fn decodeSignature(encoded: []const u8) ![64]u8 {
    var sig: [64]u8 = undefined;
    if (try base64.Decoder.calcSizeForSlice(encoded) != sig.len) return error.InvalidSignatureSize;
    try base64.Decoder.decode(&sig, encoded);
    return sig;
}

fn hex(value: []const u8, len: usize, lower: bool) bool {
    if (value.len != len) return false;
    for (value) |c| if (!std.ascii.isHex(c) or (lower and std.ascii.isUpper(c))) return false;
    return true;
}

fn safeFile(file: []const u8) bool {
    if (file.len == 0 or file.len > 200 or file[0] == '.' or file[file.len - 1] == '.') return false;
    for (file) |c| if (!(std.ascii.isAlphanumeric(c) or c == '.' or c == '-' or c == '_')) return false;
    return true;
}

pub fn httpsUri(url: []const u8) !std.Uri {
    if (!std.mem.startsWith(u8, url, "https://")) return error.InvalidAssetUrl;
    for (url) |c| if (c <= ' ' or c >= 0x7f or c == '\\') return error.InvalidAssetUrl;
    const uri = try std.Uri.parse(url);
    try checkHttpsUri(uri);
    return uri;
}

pub fn checkHttpsUri(uri: std.Uri) !void {
    const host = uri.host orelse return error.InvalidAssetUrl;
    if (!std.ascii.eqlIgnoreCase(uri.scheme, "https") or host.isEmpty() or uri.user != null or uri.password != null or uri.fragment != null) return error.InvalidAssetUrl;
}

pub fn validVersion(s: []const u8) bool {
    if (s.len > 40) return false;
    if (numericVersion(s)) return true;
    _ = std.SemanticVersion.parse(s) catch return false;
    return true;
}

fn digits(s: []const u8) bool {
    if (s.len == 0) return false;
    for (s) |c| if (!std.ascii.isDigit(c)) return false;
    return true;
}

pub fn numericVersion(s: []const u8) bool {
    if (s.len > 40) return false;
    var it = std.mem.splitScalar(u8, s, '.');
    while (it.next()) |part| {
        if (!digits(part)) return false;
        _ = std.fmt.parseInt(u64, part, 10) catch return false;
    }
    return true;
}

fn utcTimestamp(stamp: []const u8) bool {
    if (stamp.len < 20 or stamp[4] != '-' or stamp[7] != '-' or
        std.ascii.toUpper(stamp[10]) != 'T' or stamp[13] != ':' or stamp[16] != ':') return false;
    var rest = stamp[19..];
    if (rest[0] == '.') {
        var end: usize = 1;
        while (end < rest.len and std.ascii.isDigit(rest[end])) : (end += 1) {}
        if (end == 1) return false;
        rest = rest[end..];
    }
    if (!std.ascii.eqlIgnoreCase(rest, "Z") and !std.mem.eql(u8, rest, "+00:00")) return false;
    const fields = [_][]const u8{ stamp[0..4], stamp[5..7], stamp[8..10], stamp[11..13], stamp[14..16], stamp[17..19] };
    var nums: [fields.len]u16 = undefined;
    for (fields, &nums) |f, *n| {
        if (!digits(f)) return false;
        n.* = std.fmt.parseInt(u16, f, 10) catch return false;
    }
    const year, const month, const day, const hour, const minute, const second = nums;
    if (year == 0 or month == 0 or month > 12 or day == 0 or hour > 23 or minute > 59 or second > 60) return false;
    const days = [_]u8{ 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 };
    const leap = year % 4 == 0 and (year % 100 != 0 or year % 400 == 0);
    return day <= days[month - 1] + @intFromBool(month == 2 and leap);
}

fn fixtureEnvelope(a: std.mem.Allocator, payload: []const u8, signed: []const u8, key_id: []const u8, pair: Ed25519.KeyPair) ![]u8 {
    const sig = (try pair.sign(signed, null)).toBytes();
    const enc = base64.Encoder;
    return std.json.Stringify.valueAlloc(a, .{
        .key_id = key_id,
        .payload = enc.encode(try a.alloc(u8, enc.calcSize(payload.len)), payload),
        .signature = enc.encode(try a.alloc(u8, enc.calcSize(sig.len)), &sig),
    }, .{});
}

test "manifest verifies the exact payload and binds it to the catalog, platform and selected channel" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const app = (try catalog.parse(a, catalog.default_json)).apps[0];
    const pair = try Ed25519.KeyPair.generateDeterministic(@splat(42));
    const trust = Trust{ .path = "kasaterm/v2", .key_id = "kasaterm-v2", .public_key = pair.public_key.toBytes(), .require_sparkle = true };
    const payload =
        \\{
        \\  "schema":"kasa-update/1","app":"kasaterm","channel":"preview",
        \\  "artifacts":{"darwin-arm64":{"version":"0.9.2-rc.1","revision":"0123456789abcdef0123456789abcdef01234567",
        \\    "published_at":"2024-02-29T12:00:00.234Z","file":"kasaterm-v0.9.2-rc.1.dmg",
        \\    "url":"https://cdn.kasa.page/mac/kasaterm.dmg","size":129,"minimum_os":"14.0",
        \\    "sha256":"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
        \\    "sparkle_ed25519":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=="}}}
    ;
    const wire = try fixtureEnvelope(a, payload, payload, trust.key_id, pair);
    const got = try verify(a, wire, trust, app, .preview, "darwin-arm64");
    try std.testing.expectEqualStrings("0.9.2-rc.1", got.latest.version);
    try std.testing.expectEqualStrings("14.0", got.minimum_os);
    try std.testing.expectEqual(@as(u64, 129), got.latest.asset.size);
    try std.testing.expect(got.sparkle_ed25519 != null);
    const dotted = try std.mem.replaceOwned(u8, a, payload, "\"0.9.2-rc.1\"", "\"2026.11.27.0143\"");
    const dotted_wire = try fixtureEnvelope(a, dotted, dotted, trust.key_id, pair);
    try std.testing.expectEqualStrings("2026.11.27.0143", (try verify(a, dotted_wire, trust, app, .preview, "darwin-arm64")).latest.version);
    try std.testing.expectError(error.BadManifest, verify(a, wire, trust, app, .stable, "darwin-arm64"));
    try std.testing.expectError(error.NotPublished, verify(a, wire, trust, app, .preview, "windows-amd64"));
    try std.testing.expectError(error.ManifestSignatureInvalid, verify(a, wire, try trustedKey(app.id), app, .preview, "darwin-arm64"));
    const wrong_id = try fixtureEnvelope(a, payload, payload, "unknown-v1", pair);
    try std.testing.expectError(error.ManifestSignatureInvalid, verify(a, wrong_id, trust, app, .preview, "darwin-arm64"));
    const changed_bytes = try fixtureEnvelope(a, payload ++ "\n", payload, trust.key_id, pair);
    try std.testing.expectError(error.ManifestSignatureInvalid, verify(a, changed_bytes, trust, app, .preview, "darwin-arm64"));

    for ([_][2][]const u8{
        .{ "kasaterm\",\"channel", "kasadesk\",\"channel" },
        .{ "2024-02-29", "2025-02-29" },
        .{ "https://cdn.kasa.page", "http://cdn.kasa.page" },
        .{ "kasaterm-v0.9.2-rc.1.dmg", "../kasaterm-v0.9.2-rc.1.dmg" },
        .{ "kasaterm-v0.9.2-rc.1.dmg", "other.dmg" },
        .{ "\"size\":129", "\"size\":0" },
        .{ "\"size\":129", "\"size\":\"129\"" },
        .{ "\"minimum_os\":\"14.0\"", "\"minimum_os\":\"14.beta\"" },
        .{ "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA==", "AA==" },
    }) |replace| {
        const invalid = try std.mem.replaceOwned(u8, a, payload, replace[0], replace[1]);
        const signed = try fixtureEnvelope(a, invalid, invalid, trust.key_id, pair);
        try std.testing.expectError(error.BadManifest, verify(a, signed, trust, app, .preview, "darwin-arm64"));
    }
}
