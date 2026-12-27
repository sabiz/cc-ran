//! `cc-ran status`：セッションの一覧をテキストで出す（spec §1.4、plan Task 9）。
//!
//! - データディレクトリ（paths.dataDir）の `cc-ran.db` を **read_only** で開く。DB もデータディレクトリも作らない。
//! - DB がなければ、`データなし` で始まる案内を stdout に出して 0 を返す。
//! - 1 行に 1 セッション。順番は v_sessions の sort_rank の昇順（store.listSessionViews の順）。行の形：
//!   `<attention を 16 桁に左寄せ> <コンテキストを 4 桁に右寄せ><推定欄 5 桁>  <display_name>`
//!   - コンテキスト：context_ratio × 100 を四捨五入した整数に `%`（例 `42%`）。context_ratio が null なら `-`。
//!   - 推定欄：window_source が fallback なら ` 推定`、それ以外は空白 5 つ（列をそろえるため）。
//! - セッションが 0 件なら `セッションなし`。
//! - 出力は platform.writeText で stdout に書く（Windows のコンソールでも日本語が文字化けしない）。
//! - DB を読めなければ、理由を stderr（platform.writeText）に出して 1 を返す。

const std = @import("std");

pub fn run(init: std.process.Init) u8 {
    _ = init;
    return 0;
}
