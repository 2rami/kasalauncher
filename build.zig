const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const core = b.createModule(.{
        .root_source_file = b.path("src/engine.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    core.addAnonymousImport("catalog.json", .{ .root_source_file = b.path("catalog/catalog.json") });

    const cli = b.addExecutable(.{
        .name = "kasalauncher-cli",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/cli.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    cli.root_module.addAnonymousImport("catalog.json", .{ .root_source_file = b.path("catalog/catalog.json") });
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
    lib.root_module.addAnonymousImport("catalog.json", .{ .root_source_file = b.path("catalog/catalog.json") });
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
        gui.root_module.addAnonymousImport("catalog.json", .{ .root_source_file = b.path("catalog/catalog.json") });
        for ([_][]const u8{ "user32", "gdi32", "gdiplus", "dwmapi", "shell32", "advapi32" }) |lib_name| gui.root_module.linkSystemLibrary(lib_name, .{});
        b.installArtifact(gui);
    }

    const run_cli = b.addRunArtifact(cli);
    run_cli.addPassthruArgs();
    b.step("run", "엔진을 화면 없이 돌린다").dependOn(&run_cli.step);

    const tests = b.addTest(.{ .root_module = core });
    const test_step = b.step("test", "코어 시험");
    test_step.dependOn(&b.addRunArtifact(tests).step);
    for ([_][]const u8{ "src/catalog.zig", "src/github.zig", "src/fleet.zig", "src/channel.zig" }) |file| {
        const t = b.addTest(.{ .root_module = b.createModule(.{
            .root_source_file = b.path(file),
            .target = target,
            .optimize = optimize,
        }) });
        t.root_module.addAnonymousImport("catalog.json", .{ .root_source_file = b.path("catalog/catalog.json") });
        test_step.dependOn(&b.addRunArtifact(t).step);
    }
}
