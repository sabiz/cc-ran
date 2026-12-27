//! `cc-ran doctor`：導入の状態を確かめて表示する（spec §1.4、plan Task 9）。**何も修正しない。**
//!
//! - DB もデータディレクトリも作らない。DB は read_only の接続で読むだけで、daemon も起動しない。
//! - 終了コードは常に 0（見つけた問題は表示するだけ）。
//! - 出力は platform.writeText で stdout に、次の行をこの順に出す。
//!   1. `データディレクトリ: <path>`。ディレクトリがなければ末尾に `（まだありません）`。
//!   2. `DB: <path>` の後に、次のどれか。
//!      - `（書き込み可）`：ファイルを読み書きで開けた（開いて閉じるだけで、何も書かない）。
//!      - `（書き込めません）`：ファイルはあるが、読み書きで開けない（読み取り専用の属性など）。
//!      - `（まだありません）`：ファイルがない。
//!   3. `daemon: 動作中` または `daemon: 停止中（次の Hook で起動します）`（v_monitor.daemon_alive）。
//!   4. `Hook の受信: ` の後に、次のどれか。
//!      - `あり（最後: <UTC の ISO 8601、例 2027-01-15T08:00:00Z>）`：last_hook_at がある。
//!      - `あり（最後: daemon の処理待ち）`：hooks_seen は 1 だが、last_hook_at がまだない。
//!      - `なし`：hooks_seen が 0、または DB がない。
//!   5. `PATH: <見つけた cc-ran のパス>`、または `PATH: cc-ran が見つかりません。<置き場所> に置いて、PATH に追加してください。`
//!      - PATH 環境変数を区切り文字（Windows は `;`、macOS は `:`）で分け、各ディレクトリに
//!        `cc-ran.exe`（Windows）か `cc-ran`（macOS）があるかを見る。最初に見つかったものを出す。
//!      - 置き場所は spec §6.1 のもの（Windows は `%LOCALAPPDATA%\cc-ran\bin`、macOS は `~/.local/bin`）。
//!   6. Hook の受信が `なし` のときだけ、プラグインの導入手順（`/plugin marketplace add` と `/plugin install cc-ran@cc-ran`）。
//! - DB はあるが読めないとき（壊れている、スキーマが新しすぎるなど）は、3 と 4 を `不明（DB を読めません: <エラー名>）` にする。

const std = @import("std");

pub fn run(init: std.process.Init) u8 {
    _ = init;
    return 0;
}
