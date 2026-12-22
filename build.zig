const std = @import("std");

/// 런처가 실어 오는 앱 아이콘(`brand/apps/<id>.png`). Windows 화면은 이 목록을 빌드에 박는다.
const app_icons = [_][]const u8{ "kasaterm", "kasadesk", "kasalite", "kasa-browser", "kasa-studio", "kasarig" };

/// 맥의 LaunchServices(`macos.zig` `locate`) — 정적 라이브러리는 Swift 링크(`macos/build-app.sh`)가 같은 틀을 붙인다.
fn linkMac(b: *std.Build, m: *std.Build.Module, target: std.Build.ResolvedTarget) void {
    if (target.result.os.tag != .macos) return;
    // 버전 번호를 박은 대상(`-Dtarget=aarch64-macos.14.0`)은 호스트 SDK 를 저절로 보지 않는다.
    if (std.zig.system.darwin.getSdk(b.allocator, b.graph.io, &target.result)) |sdk| {
        m.addSystemFrameworkPath(.{ .cwd_relative = b.pathJoin(&.{ sdk, "System/Library/Frameworks" }) });
        m.addLibraryPath(.{ .cwd_relative = b.pathJoin(&.{ sdk, "usr/lib" }) });
    }
    m.linkFramework("CoreServices", .{});
    m.linkFramework("CoreFoundation", .{});
}

/// 빌드에 박는 것들 — 앱 목록과 브랜드.
fn embed(b: *std.Build, m: *std.Build.Module) void {
    m.addAnonymousImport("catalog.json", .{ .root_source_file = b.path("catalog/catalog.json") });
    m.addAnonymousImport("brand.json", .{ .root_source_file = b.path("brand/brand.json") });
    m.addAnonymousImport("launcher-icon-128.png", .{ .root_source_file = b.path("brand/launcher-icon-128.png") });
}

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const core = b.createModule(.{
        .root_source_file = b.path("src/engine.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    embed(b, core);

    const cli = b.addExecutable(.{
        .name = "kasalauncher-cli",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/cli.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    embed(b, cli.root_module);
    linkMac(b, cli.root_module, target);
    b.installArtifact(cli);

    const lib = b.addLibrary(.{
        .name = "kasalauncher",
        .linkage = .static,
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/api.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    embed(b, lib.root_module);
    // Swift 링커는 Zig 의 런타임 함수(f128 등)를 모른다 — 라이브러리에 같이 싣는다.
    lib.bundle_compiler_rt = true;
    b.installArtifact(lib);
    b.installFile("include/kasalauncher.h", "include/kasalauncher.h");

    if (target.result.os.tag == .windows) {
        const gui = b.addExecutable(.{
            .name = "KasaLauncher",
            .root_module = b.createModule(.{
                .root_source_file = b.path("src/winui.zig"),
                .target = target,
                .optimize = optimize,
            }),
        });
        gui.subsystem = .windows;
        gui.root_module.addWin32ResourceFile(.{ .file = b.path("windows/app.rc") });
        embed(b, gui.root_module);
        for ([_][]const u8{ "google-48.png", "github-48.png", "github-white-48.png" }) |png| {
            gui.root_module.addAnonymousImport(png, .{ .root_source_file = b.path(b.fmt("brand/providers/{s}", .{png})) });
        }
        for (app_icons) |id| {
            gui.root_module.addAnonymousImport(b.fmt("app-{s}.png", .{id}), .{ .root_source_file = b.path(b.fmt("brand/apps/{s}.png", .{id})) });
        }
        for ([_][]const u8{ "user32", "gdi32", "gdiplus", "dwmapi", "shell32", "advapi32", "shlwapi" }) |lib_name| gui.root_module.linkSystemLibrary(lib_name, .{});
        b.installArtifact(gui);
    }

    const run_cli = b.addRunArtifact(cli);
    run_cli.addPassthruArgs();
    b.step("run", "엔진을 화면 없이 돌린다").dependOn(&run_cli.step);

    linkMac(b, core, target);
    const tests = b.addTest(.{ .root_module = core });
    const test_step = b.step("test", "코어 시험");
    test_step.dependOn(&b.addRunArtifact(tests).step);
    for ([_][]const u8{ "src/catalog.zig", "src/github.zig", "src/fleet.zig", "src/channel.zig", "src/brand.zig", "src/kasaterm.zig" }) |file| {
        const t = b.addTest(.{ .root_module = b.createModule(.{
            .root_source_file = b.path(file),
            .target = target,
            .optimize = optimize,
        }) });
        embed(b, t.root_module);
        if (std.mem.eql(u8, file, "src/fleet.zig")) linkMac(b, t.root_module, target);
        test_step.dependOn(&b.addRunArtifact(t).step);
    }
}
