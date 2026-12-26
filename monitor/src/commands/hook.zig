//! `cc-ran hook`（spec §1.2、§1.3、§6.3）。Claude Code の Hook から呼ばれる。
//!
//! 必ず守ること：
//! - **どんな場合も 0 を返す。** エラーは外に出さない（exit 2 は Claude Code をブロックする）。
//! - **stdout と stderr に何も書かない。**
//! - 保存するのは hook_input.parse が取り出した許可リストの項目だけ。
//!
//! 処理の流れ：
//! 1. stdin を最後まで読む（上限 max_stdin_bytes。超えたら何もせず 0）。
//! 2. 受信時刻（UTC の epoch ミリ秒）と、環境変数 CLAUDE_CODE_DISABLE_1M_CONTEXT があるかどうかを添えて
//!    hook_input.parse。読めなければ何もせず 0。
//! 3. paths.dataDir でデータディレクトリを決めて作る（なければ。途中のディレクトリも）。作れなければ 0。
//! 4. `<データディレクトリ>/cc-ran.db` を read_write_create、busy_timeout 500ms で開き、ensureSchema、insertEvent。
//!    ロックが取れない（Busy）などで失敗したら、イベントを捨てて 0。
//! 5. heartbeatAge が null か daemon_restart_after_ms 以上なら、自分自身の実行ファイルを
//!    `daemon` の引数で platform.spawnDetached する（作業ディレクトリはデータディレクトリ）。
//!    起動に失敗しても 0。

const std = @import("std");

/// stdin から読む上限。これを超える入力は捨てる。
pub const max_stdin_bytes: usize = 16 * 1024 * 1024;
/// heartbeat がこれ以上古ければ（または記録がなければ）daemon を起動する。
pub const daemon_restart_after_ms: i64 = 10_000;

/// 常に 0 を返す。
pub fn run(init: std.process.Init) u8 {
    _ = init;
    return 0;
}
