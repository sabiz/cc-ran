//! データディレクトリと sessions ディレクトリの場所（spec §5.1、§2）。
//! 環境変数と OS は引数で受け取る。パスの文字列を作るだけで、ファイルシステムには触らない。

const std = @import("std");

/// cc-ran のデータディレクトリ（`cc-ran.db` と `config.json` を置く場所）。
/// - `CC_RAN_HOME` が空でなければ、その値をそのまま使う。
/// - Windows：`%LOCALAPPDATA%\cc-ran`。macOS：`$HOME/Library/Application Support/cc-ran`。
/// - 区切りは引数 `os` のものを使う（実行中の OS ではない）。
/// - 必要な環境変数がない、または空なら error.MissingEnvironment。Windows と macOS 以外は error.UnsupportedOs。
/// - 返す文字列は gpa で確保したもので、呼び出し側が解放する。
pub fn dataDir(gpa: std.mem.Allocator, env: *const std.process.Environ.Map, os: std.Target.Os.Tag) ![]u8 {
    _ = gpa;
    _ = env;
    _ = os;
    return error.NotImplemented;
}

/// Claude Code のセッションファイルのディレクトリ。読むだけで、cc-ran はここに書き込まない。
/// - `CLAUDE_CONFIG_DIR` が空でなければ、その下の `sessions`。
/// - Windows：`%USERPROFILE%\.claude\sessions`。macOS：`$HOME/.claude/sessions`。
/// - 区切り、エラー、戻り値の所有は dataDir と同じ。
pub fn sessionsDir(gpa: std.mem.Allocator, env: *const std.process.Environ.Map, os: std.Target.Os.Tag) ![]u8 {
    _ = gpa;
    _ = env;
    _ = os;
    return error.NotImplemented;
}
