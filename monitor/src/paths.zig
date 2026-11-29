//! データディレクトリと sessions ディレクトリの場所（spec §5.1、§2）。
//! 環境変数と OS は引数で受け取る。パスの文字列を作るだけで、ファイルシステムには触らない。

const std = @import("std");

/// 環境変数の値を返す。ないときと空のときは、どちらも null（空の値は設定されていないとみなす）。
fn nonEmpty(env: *const std.process.Environ.Map, key: []const u8) ?[]const u8 {
    const value = env.get(key) orelse return null;
    return if (value.len == 0) null else value;
}

/// cc-ran のデータディレクトリ（`cc-ran.db` と `config.json` を置く場所）。
/// - `CC_RAN_HOME` が空でなければ、その値をそのまま使う。
/// - Windows：`%LOCALAPPDATA%\cc-ran`。macOS：`$HOME/Library/Application Support/cc-ran`。
/// - 区切りは引数 `os` のものを使う（実行中の OS ではない）。
/// - 必要な環境変数がない、または空なら error.MissingEnvironment。Windows と macOS 以外は error.UnsupportedOs。
/// - 返す文字列は gpa で確保したもので、呼び出し側が解放する。
pub fn dataDir(gpa: std.mem.Allocator, env: *const std.process.Environ.Map, os: std.Target.Os.Tag) ![]u8 {
    if (nonEmpty(env, "CC_RAN_HOME")) |cc_ran_home| {
        return gpa.dupe(u8, cc_ran_home);
    }
    // 後ろに付ける部分は OS ごとに決まった文字列なので、区切りも中に書いておく。
    const base_key, const suffix = switch (os) {
        .windows => .{ "LOCALAPPDATA", "\\cc-ran" },
        .macos => .{ "HOME", "/Library/Application Support/cc-ran" },
        else => return error.UnsupportedOs,
    };
    const base_path = nonEmpty(env, base_key) orelse return error.MissingEnvironment;
    return std.fmt.allocPrint(gpa, "{s}{s}", .{ base_path, suffix });
}

/// Claude Code のセッションファイルのディレクトリ。読むだけで、cc-ran はここに書き込まない。
/// - `CLAUDE_CONFIG_DIR` が空でなければ、その下の `sessions`。
/// - Windows：`%USERPROFILE%\.claude\sessions`。macOS：`$HOME/.claude/sessions`。
/// - 区切り、エラー、戻り値の所有は dataDir と同じ。
pub fn sessionsDir(gpa: std.mem.Allocator, env: *const std.process.Environ.Map, os: std.Target.Os.Tag) ![]u8 {
    // CLAUDE_CONFIG_DIR は利用者が書いた値で、その後ろに区切りを足すので、区切りを変数で持つ。
    const sep, const base_key = switch (os) {
        .windows => .{ "\\", "USERPROFILE" },
        .macos => .{ "/", "HOME" },
        else => return error.UnsupportedOs,
    };
    if (nonEmpty(env, "CLAUDE_CONFIG_DIR")) |claude_config_dir| {
        return std.fmt.allocPrint(gpa, "{s}{s}sessions", .{ claude_config_dir, sep });
    }
    const base_path = nonEmpty(env, base_key) orelse return error.MissingEnvironment;
    return std.fmt.allocPrint(gpa, "{s}{s}.claude{s}sessions", .{ base_path, sep, sep });
}
