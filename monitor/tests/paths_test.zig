const std = @import("std");
const cc_ran = @import("cc_ran");

const paths = cc_ran.paths;
const Map = std.process.Environ.Map;

const PathFn = *const fn (std.mem.Allocator, *const Map, std.Target.Os.Tag) anyerror![]u8;

/// pairs（名前と値の組）から環境変数の表を作る。
fn envOf(pairs: []const [2][]const u8) !Map {
    var env = Map.init(std.testing.allocator);
    errdefer env.deinit();
    for (pairs) |pair| try env.put(pair[0], pair[1]);
    return env;
}

/// f を呼び、結果が expected と一致することを確かめる（結果は解放する）。
fn expectPath(expected: []const u8, f: PathFn, pairs: []const [2][]const u8, os: std.Target.Os.Tag) !void {
    var env = try envOf(pairs);
    defer env.deinit();
    const actual = try f(std.testing.allocator, &env, os);
    defer std.testing.allocator.free(actual);
    try std.testing.expectEqualStrings(expected, actual);
}

fn expectPathError(expected: anyerror, f: PathFn, pairs: []const [2][]const u8, os: std.Target.Os.Tag) !void {
    var env = try envOf(pairs);
    defer env.deinit();
    if (f(std.testing.allocator, &env, os)) |actual| {
        defer std.testing.allocator.free(actual);
        std.debug.print("エラーではなく {s} が返りました\n", .{actual});
        return error.TestExpectedError;
    } else |err| {
        try std.testing.expectEqual(expected, err);
    }
}

fn dataDir(gpa: std.mem.Allocator, env: *const Map, os: std.Target.Os.Tag) anyerror![]u8 {
    return paths.dataDir(gpa, env, os);
}

fn sessionsDir(gpa: std.mem.Allocator, env: *const Map, os: std.Target.Os.Tag) anyerror![]u8 {
    return paths.sessionsDir(gpa, env, os);
}

/// 両方の OS の変数をそろえた表。OS ごとに、使う変数だけが結果に効く。
const all_vars = [_][2][]const u8{
    .{ "LOCALAPPDATA", "C:\\Users\\demo\\AppData\\Local" },
    .{ "USERPROFILE", "C:\\Users\\demo" },
    .{ "HOME", "/Users/demo" },
};

// ---------------------------------------------------------------------------
// dataDir
// ---------------------------------------------------------------------------

test "paths.dataDir: Windows uses LOCALAPPDATA" {
    try expectPath("C:\\Users\\demo\\AppData\\Local\\cc-ran", dataDir, &all_vars, .windows);
}

test "paths.dataDir: macOS uses HOME/Library/Application Support" {
    try expectPath("/Users/demo/Library/Application Support/cc-ran", dataDir, &all_vars, .macos);
}

test "paths.dataDir: CC_RAN_HOME comes first on both OSes" {
    const vars = all_vars ++ [_][2][]const u8{.{ "CC_RAN_HOME", "D:\\cc-ran-test" }};
    try expectPath("D:\\cc-ran-test", dataDir, &vars, .windows);
    try expectPath("D:\\cc-ran-test", dataDir, &vars, .macos);
}

test "paths.dataDir: CC_RAN_HOME alone is enough" {
    try expectPath("/tmp/cc-ran-test", dataDir, &.{.{ "CC_RAN_HOME", "/tmp/cc-ran-test" }}, .windows);
    try expectPath("/tmp/cc-ran-test", dataDir, &.{.{ "CC_RAN_HOME", "/tmp/cc-ran-test" }}, .macos);
}

test "paths.dataDir: an empty CC_RAN_HOME is ignored" {
    const vars = all_vars ++ [_][2][]const u8{.{ "CC_RAN_HOME", "" }};
    try expectPath("C:\\Users\\demo\\AppData\\Local\\cc-ran", dataDir, &vars, .windows);
    try expectPath("/Users/demo/Library/Application Support/cc-ran", dataDir, &vars, .macos);
}

test "paths.dataDir: a missing or empty variable is MissingEnvironment" {
    // Windows は HOME があっても LOCALAPPDATA を使う。macOS は LOCALAPPDATA があっても HOME を使う。
    try expectPathError(error.MissingEnvironment, dataDir, &.{.{ "HOME", "/Users/demo" }}, .windows);
    try expectPathError(error.MissingEnvironment, dataDir, &.{.{ "LOCALAPPDATA", "C:\\Users\\demo\\AppData\\Local" }}, .macos);
    try expectPathError(error.MissingEnvironment, dataDir, &.{.{ "LOCALAPPDATA", "" }}, .windows);
    try expectPathError(error.MissingEnvironment, dataDir, &.{.{ "HOME", "" }}, .macos);
    try expectPathError(error.MissingEnvironment, dataDir, &.{}, .windows);
}

test "paths.dataDir: non-ASCII values are kept as they are" {
    try expectPath("C:\\Users\\ユーザー\\AppData\\Local\\cc-ran", dataDir, &.{.{ "LOCALAPPDATA", "C:\\Users\\ユーザー\\AppData\\Local" }}, .windows);
    try expectPath("/Users/ユーザー/Library/Application Support/cc-ran", dataDir, &.{.{ "HOME", "/Users/ユーザー" }}, .macos);
    try expectPath("C:\\テスト\\データ", dataDir, &.{.{ "CC_RAN_HOME", "C:\\テスト\\データ" }}, .windows);
}

test "paths.dataDir: other OSes are UnsupportedOs" {
    try expectPathError(error.UnsupportedOs, dataDir, &all_vars, .linux);
}

// ---------------------------------------------------------------------------
// sessionsDir
// ---------------------------------------------------------------------------

test "paths.sessionsDir: Windows uses USERPROFILE\\.claude\\sessions" {
    try expectPath("C:\\Users\\demo\\.claude\\sessions", sessionsDir, &all_vars, .windows);
}

test "paths.sessionsDir: macOS uses HOME/.claude/sessions" {
    try expectPath("/Users/demo/.claude/sessions", sessionsDir, &all_vars, .macos);
}

test "paths.sessionsDir: CLAUDE_CONFIG_DIR comes first, joined with the separator of the OS" {
    try expectPath("D:\\claude-alt\\sessions", sessionsDir, &(all_vars ++ [_][2][]const u8{.{ "CLAUDE_CONFIG_DIR", "D:\\claude-alt" }}), .windows);
    try expectPath("/opt/claude-alt/sessions", sessionsDir, &(all_vars ++ [_][2][]const u8{.{ "CLAUDE_CONFIG_DIR", "/opt/claude-alt" }}), .macos);
}

test "paths.sessionsDir: CLAUDE_CONFIG_DIR alone is enough, and an empty one is ignored" {
    try expectPath("/opt/claude-alt/sessions", sessionsDir, &.{.{ "CLAUDE_CONFIG_DIR", "/opt/claude-alt" }}, .macos);
    try expectPath("/Users/demo/.claude/sessions", sessionsDir, &(all_vars ++ [_][2][]const u8{.{ "CLAUDE_CONFIG_DIR", "" }}), .macos);
}

test "paths.sessionsDir: CC_RAN_HOME does not move the sessions directory" {
    try expectPath("/Users/demo/.claude/sessions", sessionsDir, &(all_vars ++ [_][2][]const u8{.{ "CC_RAN_HOME", "/tmp/cc-ran-test" }}), .macos);
}

test "paths.sessionsDir: a missing or empty variable is MissingEnvironment" {
    // Windows は HOME ではなく USERPROFILE を使う。
    try expectPathError(error.MissingEnvironment, sessionsDir, &.{.{ "HOME", "C:\\Users\\demo" }}, .windows);
    try expectPathError(error.MissingEnvironment, sessionsDir, &.{.{ "USERPROFILE", "C:\\Users\\demo" }}, .macos);
    try expectPathError(error.MissingEnvironment, sessionsDir, &.{.{ "USERPROFILE", "" }}, .windows);
    try expectPathError(error.MissingEnvironment, sessionsDir, &.{}, .macos);
}

test "paths.sessionsDir: non-ASCII values are kept as they are" {
    try expectPath("C:\\Users\\ユーザー\\.claude\\sessions", sessionsDir, &.{.{ "USERPROFILE", "C:\\Users\\ユーザー" }}, .windows);
    try expectPath("/Users/ユーザー/.claude/sessions", sessionsDir, &.{.{ "HOME", "/Users/ユーザー" }}, .macos);
}

test "paths.sessionsDir: other OSes are UnsupportedOs" {
    try expectPathError(error.UnsupportedOs, sessionsDir, &all_vars, .linux);
}

comptime {
    std.testing.refAllDecls(paths);
}
