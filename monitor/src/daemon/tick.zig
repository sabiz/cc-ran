//! daemon の 1 回分の処理（spec §1.2、§3、§4、§5.3）。
//! events、セッションファイル、transcript を session_id で統合し、sessions と monitor_state に書く。
//!
//! 1 回の tick の流れ（読むのはトランザクションの外、書くのは最後に 1 つのトランザクションの中）：
//! 1. 読む：sessions の全行、last_processed_seq より後の events（全部）、セッションファイル。
//! 2. events を seq の順に適用する（reducer.apply）。
//! 3. セッションファイルを統合する。
//! 4. 生存確認（pid と procStart）。
//! 5. reconcile（中断したターンを idle に戻す）。
//! 6. コンテキスト（transcript → モデル、使用量、ウィンドウ、段階）。
//! 7. 表示名。
//! 8. 削除する行を決める（ended の猶予切れ、pid のない行の 24 時間切れ）。
//! 9. 残った行の順位（rank.assign）。
//! 10. BEGIN IMMEDIATE → 残った行を upsert、消す行を delete、markProcessed、pruneEvents → COMMIT。
//!     途中で失敗したら rollback し、何も書かない（last_processed_seq も進めない）。
//!
//! 統合の規則（すべて session_id がキー）：
//! - events から作る新しい行：attention は reducer.initial(received_at)、origin は local。
//! - events の値：cwd、transcript_path、model は、null でない値が来たら上書きする。
//!   disable_1m は、一度 true が来たら、その行では true のまま（後の false で消さない）。
//!   last_event_seq は適用したイベントの seq、last_activity_at は received_at との大きいほう。
//!   attention は reducer.apply の結果。ended になったら ended_at = received_at、ended でなくなったら ended_at = null。
//! - セッションファイルの値：pid、proc_start は、ファイルの値で上書きする（ファイルが正）。
//!   name はファイルの値（null でなければ）。kind はファイルの値（unknown でなければ）。
//!   cwd は、行の cwd が null のときだけ、ファイルの値を入れる（Hook の値を優先）。
//!   last_activity_at は status_updated_at との大きいほう。
//! - Hook のイベントがまだない行（last_event_seq が null）は、attention をファイルの status で決める：
//!   busy → working、それ以外（idle、unknown）→ idle。変わったら attention_since = status_updated_at（なければ now）。
//!   ただし ended の行で、ファイルの pid と proc_start が記録と同じなら、ended のまま。
//! - まだ行のない session_id のファイルは、そのプロセスが死んでいれば（下の生存確認で ended になる条件なら）行を作らない。
//!   猶予切れで消した行が、残ったファイルから生き返らないようにするため。
//! - 同じ session_id のファイルが複数あるときの扱いは決めない（テストしない）。
//! - 生存確認：ended でなく pid が記録されている行で、prober.isAlive が false、または
//!   記録の proc_start と prober.processStart がどちらも null でなく、異なれば、ended にする
//!   （attention_since = now、ended_at = now、attention_agent_id = null）。
//! - reconcile：すべての行で、そのセッションのファイルがあれば reducer.reconcile(state, status, status_updated_at, now)。
//! - コンテキスト：transcript_path のある行で transcript.readUsage を呼ぶ。読めたら model = usage.model。
//!   used（読めなければ null）と model で context.resolveWindow、context.level を計算する。
//!   ファイルがない、または読めない（OutOfMemory 以外のエラー）なら used は null。
//! - display_name は session_file.displayName(name, cwd, session_id)。
//! - 削除：ended で now - ended_at >= config.ended_grace_ms の行。pid が null で now - last_activity_at >= hook_only_ttl_ms の行。
//! - markProcessed(最後に適用した seq, 適用したイベントの received_at の最大)。イベントがなければ (前の値, null)。
//! - pruneEvents(処理済みの seq, now - event_retention_ms)。
//! - sessions_dir がなければ、ファイルは 0 件として続ける。それ以外の読み取りエラーは tick のエラーにする。

const std = @import("std");
const model = @import("../model.zig");
const store_mod = @import("../store.zig");
const context = @import("../context.zig");
const config_mod = @import("../config.zig");

const Io = std.Io;
const Allocator = std.mem.Allocator;
const Store = store_mod.Store;
const ModelTable = context.ModelTable;
const Config = config_mod.Config;

/// pid が分からない（Hook だけの）行を、最後の活動から消すまでの時間（24 時間）。
pub const hook_only_ttl_ms: i64 = 24 * 60 * 60 * 1000;
/// 処理済みのイベントを残す時間（24 時間、spec §9）。
pub const event_retention_ms: i64 = 24 * 60 * 60 * 1000;

/// プロセスの生存確認。本物は platform を呼び、テストでは偽物に差し替える。
pub const Prober = struct {
    ctx: *anyopaque,
    /// pid のプロセスが生きていれば true。
    isAlive: *const fn (ctx: *anyopaque, pid: i64) bool,
    /// pid のプロセスの開始時刻（不透明な文字列）。分からなければ null。返した値は gpa で確保したもので、呼び出し側が解放する。
    processStart: *const fn (ctx: *anyopaque, gpa: Allocator, pid: i64) ?[]u8,
};

pub const Context = struct {
    io: Io,
    gpa: Allocator,
    store: *Store,
    sessions_dir: []const u8,
    table: ModelTable,
    config: *const Config,
    prober: Prober,
};

/// 1 回分の処理。上の流れと規則のとおり。
pub fn tick(ctx: *Context, now: i64) !void {
    _ = ctx;
    _ = now;
    return error.NotImplemented;
}
