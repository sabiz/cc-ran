//! cc-ran.db の読み書き（spec §5.2、§5.3）。SQLite の C API は sqlite_c.zig の宣言を使う。
//! スキーマの正本は contracts/schema/001_init.sql（root.zig の `init_sql` に埋め込んである）。
//!
//! エラーの決まり（SQLite の結果コードとの対応）：
//! - error.Busy：busy_timeout の間にロックが取れなかった（SQLITE_BUSY、SQLITE_LOCKED）。
//! - error.ReadOnly：read_only で開いた接続で書こうとした（SQLITE_READONLY）。
//! - error.CantOpen：開けなかった（SQLITE_CANTOPEN。read_only で DB がない場合を含む）。
//! - error.SchemaTooNew：`user_version` がこのバージョンの知らない値（2 以上）。
//! - error.SqliteFailed：上のどれでもない失敗。
//! - error.OutOfMemory：arena や gpa の確保に失敗した。

const std = @import("std");
const c = @import("sqlite_c");
const model = @import("model.zig");

const EventRow = model.EventRow;
const StoredEvent = model.StoredEvent;

/// sessions テーブルの 1 行（列と同じ順）。書くのは daemon だけ。
/// 文字列は、loadSessions では arena で確保したもの。upsertSession では呼び出し側のもの。
pub const SessionRow = struct {
    session_id: []const u8,
    origin: model.Origin = .local,
    pid: ?i64 = null,
    proc_start: ?[]const u8 = null,
    name: ?[]const u8 = null,
    display_name: []const u8,
    cwd: ?[]const u8 = null,
    kind: model.Kind = .unknown,
    transcript_path: ?[]const u8 = null,
    model: ?[]const u8 = null,
    disable_1m: bool = false,
    attention: model.Attention,
    attention_since: i64,
    /// needs_* や error を起こしたエージェント。null はメインのエージェント。
    attention_agent_id: ?[]const u8 = null,
    last_event_seq: ?i64 = null,
    last_activity_at: i64,
    ended_at: ?i64 = null,
    context_used_tokens: ?i64 = null,
    context_window_tokens: ?i64 = null,
    context_level: model.ContextLevel = .unknown,
    window_source: model.WindowSource = .unknown,
    sort_rank: i64,
};

pub const Store = struct {
    db: *c.sqlite3,

    pub const Mode = enum { read_write_create, read_only };

    /// DB を開き、busy_timeout を設定する。パスは UTF-8。
    /// - read_write_create：なければ作る。read_only：なければ error.CantOpen で、ファイルを作らない。
    /// - スキーマは適用しない（ensureSchema を呼ぶ）。
    pub fn open(path: [:0]const u8, mode: Mode, busy_timeout_ms: i32) !Store {
        _ = path;
        _ = mode;
        _ = busy_timeout_ms;
        return error.NotImplemented;
    }

    /// 接続を閉じる。失敗しても何もしない。
    pub fn close(self: *Store) void {
        _ = self;
    }

    /// WAL に切り替え（トランザクションの外で）、BEGIN IMMEDIATE の中で `user_version` を読み直す。
    /// 0 なら 001_init.sql を流し、1 なら何もしない。2 以上は error.SchemaTooNew。
    /// 何度呼んでもよい。複数の接続から同時に呼んでもよい（ロックが取れなければ error.Busy）。
    pub fn ensureSchema(self: *Store) !void {
        _ = self;
        return error.NotImplemented;
    }

    /// events に 1 行追記する。origin は `local`、source は `hook`。
    /// BEGIN IMMEDIATE の短いトランザクションで書く。ロックが取れなければ error.Busy。
    pub fn insertEvent(self: *Store, row: EventRow) !void {
        _ = self;
        _ = row;
        return error.NotImplemented;
    }

    /// seq より後のイベントを、seq の昇順で最大 limit 件返す。文字列は arena で確保する。
    pub fn eventsAfter(self: *Store, arena: std.mem.Allocator, seq: i64, limit: u32) ![]StoredEvent {
        _ = self;
        _ = arena;
        _ = seq;
        _ = limit;
        return error.NotImplemented;
    }

    /// 最後の heartbeat から now までの経過（ms）。heartbeat が記録されていなければ null。
    pub fn heartbeatAge(self: *Store, now: i64) !?i64 {
        _ = self;
        _ = now;
        return error.NotImplemented;
    }

    /// session_id の行を、row の値で丸ごと置き換える（なければ追加する）。row の null は NULL として書く。
    pub fn upsertSession(self: *Store, row: SessionRow) !void {
        _ = self;
        _ = row;
        return error.NotImplemented;
    }

    /// session_id の行を消す。行がなくてもエラーにしない。
    pub fn deleteSession(self: *Store, session_id: []const u8) !void {
        _ = self;
        _ = session_id;
        return error.NotImplemented;
    }

    /// sessions の全行。順序は決めない。文字列は arena で確保する。
    pub fn loadSessions(self: *Store, arena: std.mem.Allocator) ![]SessionRow {
        _ = self;
        _ = arena;
        return error.NotImplemented;
    }

    /// 単一起動ロックを取る（BEGIN IMMEDIATE の中で判定と書き込みを行う）。
    /// - heartbeat がないか、now との差が `monitor_state.daemon_stale_ms` より大きければ、
    ///   pid、proc_start、heartbeat（= now）を書いて true。
    /// - そうでなければ何も書かずに false（差がちょうど daemon_stale_ms なら、まだ生きているとみなす）。
    pub fn tryAcquireDaemonLock(self: *Store, pid: i64, proc_start: ?[]const u8, now: i64) !bool {
        _ = self;
        _ = pid;
        _ = proc_start;
        _ = now;
        return error.NotImplemented;
    }

    /// 記録された daemon_pid が pid のときだけ heartbeat を now にして true。
    /// 別の pid にロックを奪われていたら、何も書かずに false。
    pub fn heartbeat(self: *Store, pid: i64, now: i64) !bool {
        _ = self;
        _ = pid;
        _ = now;
        return error.NotImplemented;
    }

    /// daemon が処理し終えた最後の seq。一度も処理していなければ 0。
    pub fn lastProcessedSeq(self: *Store) !i64 {
        _ = self;
        return error.NotImplemented;
    }

    /// last_processed_seq を seq にする。last_hook_at が null でなければ、それを記録して hooks_seen = 1 にする。
    /// null のときは、前に記録した last_hook_at と hooks_seen を変えない。
    pub fn markProcessed(self: *Store, seq: i64, last_hook_at: ?i64) !void {
        _ = self;
        _ = seq;
        _ = last_hook_at;
        return error.NotImplemented;
    }

    /// 処理済み（seq が processed_seq 以下）で、received_at が older_than より前のイベントを消す。
    /// received_at がちょうど older_than のものは残す。
    pub fn pruneEvents(self: *Store, processed_seq: i64, older_than: i64) !void {
        _ = self;
        _ = processed_seq;
        _ = older_than;
        return error.NotImplemented;
    }

    /// WAL を DB に書き戻し、WAL ファイルを 0 バイトにする（TRUNCATE）。読み手がいて終わらなければ error.Busy。
    pub fn checkpoint(self: *Store) !void {
        _ = self;
        return error.NotImplemented;
    }

    /// BEGIN IMMEDIATE。ロックが取れなければ error.Busy。
    pub fn begin(self: *Store) !void {
        _ = self;
        return error.NotImplemented;
    }

    pub fn commit(self: *Store) !void {
        _ = self;
        return error.NotImplemented;
    }

    /// ROLLBACK。失敗しても何もしない（エラーの後始末で呼ぶため）。
    pub fn rollback(self: *Store) void {
        _ = self;
    }
};
