const std = @import("std");

/// テストファイルはここに 1 つずつ登録する（src/ の中には test ブロックを書かない）。
const test_files = [_][]const u8{
    "tests/smoke_test.zig",
    "tests/sqlite_link_test.zig",
    "tests/model_test.zig",
    "tests/reducer_test.zig",
    "tests/config_test.zig",
    "tests/context_test.zig",
    "tests/rank_test.zig",
    "tests/hook_input_test.zig",
    "tests/session_file_test.zig",
    "tests/transcript_test.zig",
    "tests/paths_test.zig",
    "tests/platform_test.zig",
    "tests/store_test.zig",
    "tests/store_concurrency_test.zig",
    "tests/tick_test.zig",
    "tests/cli_hook_test.zig",
    "tests/cli_daemon_test.zig",
    "tests/cli_status_test.zig",
};

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const sqlite = b.addLibrary(.{
        .linkage = .static,
        .name = "sqlite3",
        .root_module = b.createModule(.{
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    sqlite.root_module.addCSourceFile(.{
        .file = b.path("vendor/sqlite/sqlite3.c"),
        .flags = &.{ "-DSQLITE_DQS=0", "-DSQLITE_THREADSAFE=1", "-DSQLITE_OMIT_LOAD_EXTENSION" },
    });

    // プロダクトコードの本体。main.zig とすべてのテストが import する。
    const cc_ran = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    cc_ran.linkLibrary(sqlite);
    cc_ran.addAnonymousImport("sqlite_c", .{ .root_source_file = b.path("src/store/sqlite_c.zig") });
    cc_ran.addAnonymousImport("init_sql", .{ .root_source_file = b.path("../contracts/schema/001_init.sql") });
    cc_ran.addAnonymousImport("models_json", .{ .root_source_file = b.path("../contracts/models.json") });

    const exe = b.addExecutable(.{
        .name = "cc-ran",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{.{ .name = "cc_ran", .module = cc_ran }},
        }),
    });
    b.installArtifact(exe);

    // テストだけが使う値。CLI のテストは、ビルドした実物の cc-ran を実行する。
    const test_options = b.addOptions();
    test_options.addOptionPathDirectory("contracts_dir", b.path("../contracts"));
    test_options.addOptionPath("cc_ran_exe", exe.getEmittedBin());

    const test_filters = b.option([]const []const u8, "test-filter", "Run only tests whose name contains this text") orelse &.{};

    const test_step = b.step("test", "Run tests");
    // CLI のテスト（tests/cli_*.zig）は本物の cc-ran を何度も起動して時間を測るので、互いに同時には走らせない。
    // 同時に走ると、コアの少ない CI（macos-latest）でプロセスの起動が遅れ、1 秒の上限を超える。
    var previous_cli_run: ?*std.Build.Step = null;
    for (test_files) |path| {
        const tests = b.addTest(.{
            .filters = test_filters,
            .root_module = b.createModule(.{
                .root_source_file = b.path(path),
                .target = target,
                .optimize = optimize,
                .link_libc = true,
                .imports = &.{.{ .name = "cc_ran", .module = cc_ran }},
            }),
        });
        tests.root_module.addOptions("test_options", test_options);
        const run = b.addRunArtifact(tests);
        if (std.mem.startsWith(u8, path, "tests/cli_")) {
            if (previous_cli_run) |previous| run.step.dependOn(previous);
            previous_cli_run = &run.step;
        }
        test_step.dependOn(&run.step);
    }
}
