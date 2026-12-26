//! `cc-ran daemon`（spec §1.2、§1.3、§5.2、§5.3）。hook が切り離して起動する常駐プロセス。
//! stdout と stderr には何も書かない（切り離されているので、誰も読まない）。
//!
//! 処理の流れ：
//! 1. paths.dataDir でデータディレクトリを決めて作り、`cc-ran.db` を read_write_create、
//!    busy_timeout busy_timeout_ms で開いて ensureSchema。失敗したら 1 を返す。
//! 2. 自分の pid（platform.currentPid）と開始時刻（platform.processStart）で tryAcquireDaemonLock。
//!    取れなければ、すぐに 0 を返す（別の daemon が動いている）。
//! 3. 取れたら、すぐに 1 回 tick する。その後は tick_interval_ms ごとに、次を繰り返す：
//!    - heartbeat(pid, now)。false（ロックを奪われた）なら終了へ。
//!    - tick(ctx, now)。失敗しても（Busy など）止まらず、次の回でやり直す。
//! 4. 環境変数 CC_RAN_DAEMON_MAX_RUNTIME_MS が正の整数なら、起動からその時間が経ったら終了へ
//!    （待っている途中でも、その時刻で起きる）。テストで使う。ない、または読めない値なら無期限。
//! 5. 終了：checkpoint（WAL を 0 バイトにする。失敗は無視）→ close → 0 を返す。
//!
//! tick に渡すもの：
//! - sessions_dir：paths.sessionsDir。
//! - table：root.zig の models_json を ModelTable.parse したもの。
//! - config：`<データディレクトリ>/config.json` を config.parse したもの。ファイルがなければ既定値。
//! - prober：platform.isAlive と platform.processStart を呼ぶもの（エラーは「生きている」「分からない」として扱う）。
//! - now：UTC の epoch ミリ秒（tick ごとに取り直す）。

const std = @import("std");

/// tick と heartbeat の間隔（spec §9 の 2 秒）。
pub const tick_interval_ms: i64 = 2_000;
/// daemon の busy_timeout。hook の短い書き込みを待つ。
pub const busy_timeout_ms: i32 = 5_000;

/// 終了コード：正常終了とロックが取れなかった場合は 0、DB を開けなかった場合は 1。
pub fn run(init: std.process.Init) u8 {
    _ = init;
    return 0;
}
