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

/// 動いている daemon（monitor_state の持ち主）。proc_start は呼び出し側の arena で確保したもの。
pub const DaemonOwner = struct { pid: i64, proc_start: ?[]const u8 };

/// v_sessions の 1 行のうち、`cc-ran status` が表示するもの。文字列は arena で確保したもの。
pub const SessionView = struct {
    session_id: []const u8,
    display_name: []const u8,
    attention: model.Attention,
    /// context_ratio。使用量かウィンドウが分からなければ null。
    context_ratio: ?f64,
    window_source: model.WindowSource,
    sort_rank: i64,
};

/// v_monitor と monitor_state.last_hook_at。`cc-ran doctor` が表示する。
pub const MonitorView = struct {
    daemon_alive: bool,
    daemon_heartbeat_at: ?i64,
    hooks_seen: bool,
    last_hook_at: ?i64,
};

pub const Store = struct {
    db: *c.sqlite3,

    pub const Mode = enum { read_write_create, read_only };

    fn returnErrorIfNeeded(code: c_int) !void {
        if (code == c.SQLITE_OK or code == c.SQLITE_ROW or code == c.SQLITE_DONE) {
            return;
        }
        return switch (code) {
            c.SQLITE_BUSY, c.SQLITE_LOCKED => error.Busy,
            c.SQLITE_READONLY => error.ReadOnly,
            c.SQLITE_CANTOPEN => error.CantOpen,
            else => error.SqliteFailed,
        };
    }

    /// DB を開き、busy_timeout を設定する。パスは UTF-8。
    /// - read_write_create：なければ作る。read_only：なければ error.CantOpen で、ファイルを作らない。
    /// - スキーマは適用しない（ensureSchema を呼ぶ）。
    pub fn open(path: [:0]const u8, mode: Mode, busy_timeout_ms: i32) !Store {
        const flag = switch (mode) {
            .read_write_create => c.SQLITE_OPEN_READWRITE | c.SQLITE_OPEN_CREATE,
            .read_only => c.SQLITE_OPEN_READONLY,
        };
        var pp_db: ?*c.sqlite3 = null;
        const result = c.sqlite3_open_v2(path, &pp_db, flag, null);
        returnErrorIfNeeded(result) catch |err| {
            // 失敗してもハンドルが作られていることがあるので、閉じてから返す。
            _ = c.sqlite3_close_v2(pp_db);
            return err;
        };
        const db = pp_db orelse return error.SqliteFailed;
        _ = c.sqlite3_busy_timeout(db, busy_timeout_ms);
        return .{ .db = db };
    }

    /// 結果を返さない SQL を流す（複数の文をセミコロンで区切ってもよい）。
    fn exec(self: *Store, sql: [*:0]const u8) !void {
        try returnErrorIfNeeded(c.sqlite3_exec(self.db, sql, null, null, null));
    }

    /// 1 行 1 列の整数を返す SQL を流し、その値を返す。行がなければ error.SqliteFailed。
    fn queryInt(self: *Store, sql: []const u8) !i64 {
        var stmt = try Stmt.prepare(self.db, sql);
        defer stmt.deinit();
        if (!try stmt.step()) return error.SqliteFailed;
        return stmt.int(0);
    }

    /// prepare した文。バインドの番号は 1 から、列の番号は 0 から（SQLite と同じ）。
    const Stmt = struct {
        raw: *c.sqlite3_stmt,

        fn prepare(db: *c.sqlite3, sql: []const u8) !Stmt {
            var raw: ?*c.sqlite3_stmt = null;
            try returnErrorIfNeeded(c.sqlite3_prepare_v2(db, sql.ptr, @intCast(sql.len), &raw, null));
            return .{ .raw = raw orelse return error.SqliteFailed };
        }

        fn deinit(self: *Stmt) void {
            _ = c.sqlite3_finalize(self.raw);
        }

        /// null は NULL としてバインドする。
        fn bindInt(self: *Stmt, index: c_int, value: ?i64) !void {
            const result = if (value) |v| c.sqlite3_bind_int64(self.raw, index, v) else c.sqlite3_bind_null(self.raw, index);
            try returnErrorIfNeeded(result);
        }

        /// null は NULL としてバインドする。文字列は SQLite 側にコピーさせる（TRANSIENT）。
        fn bindText(self: *Stmt, index: c_int, value: ?[]const u8) !void {
            const result = if (value) |v|
                c.sqlite3_bind_text(self.raw, index, v.ptr, @intCast(v.len), c.SQLITE_TRANSIENT)
            else
                c.sqlite3_bind_null(self.raw, index);
            try returnErrorIfNeeded(result);
        }

        /// 行があれば true、もう行がなければ false。
        fn step(self: *Stmt) !bool {
            const result = c.sqlite3_step(self.raw);
            try returnErrorIfNeeded(result);
            return result == c.SQLITE_ROW;
        }

        fn isNull(self: *Stmt, column: c_int) bool {
            return c.sqlite3_column_type(self.raw, column) == c.SQLITE_NULL;
        }

        fn int(self: *Stmt, column: c_int) i64 {
            return c.sqlite3_column_int64(self.raw, column);
        }

        fn optInt(self: *Stmt, column: c_int) ?i64 {
            return if (self.isNull(column)) null else self.int(column);
        }

        fn optReal(self: *Stmt, column: c_int) ?f64 {
            return if (self.isNull(column)) null else c.sqlite3_column_double(self.raw, column);
        }

        /// 文字列を arena にコピーして返す（SQLite の指す先は次の step や finalize で無効になる）。
        fn text(self: *Stmt, arena: std.mem.Allocator, column: c_int) ![]const u8 {
            const ptr = c.sqlite3_column_text(self.raw, column) orelse return "";
            const len: usize = @intCast(c.sqlite3_column_bytes(self.raw, column));
            return try arena.dupe(u8, ptr[0..len]);
        }

        fn optText(self: *Stmt, arena: std.mem.Allocator, column: c_int) !?[]const u8 {
            return if (self.isNull(column)) null else try self.text(arena, column);
        }

        /// 列挙値は、タグ名をそのまま TEXT として書く（スキーマの CHECK と同じ綴り）。
        fn bindEnum(self: *Stmt, index: c_int, value: anytype) !void {
            try self.bindText(index, @tagName(value));
        }

        /// TEXT の列を列挙値に戻す。知らない綴りは error.SqliteFailed（CHECK があるので通常は起きない）。
        fn enumValue(self: *Stmt, comptime E: type, column: c_int) !E {
            const ptr = c.sqlite3_column_text(self.raw, column) orelse return error.SqliteFailed;
            const len: usize = @intCast(c.sqlite3_column_bytes(self.raw, column));
            return std.meta.stringToEnum(E, ptr[0..len]) orelse error.SqliteFailed;
        }
    };

    /// 接続を閉じる。失敗しても何もしない。
    pub fn close(self: *Store) void {
        _ = c.sqlite3_close_v2(self.db);
    }

    /// まず `user_version` を読み、1 ならロックを取らずに終える（2 以上は error.SchemaTooNew）。
    /// 0 なら WAL に切り替え（トランザクションの外で）、BEGIN IMMEDIATE の中で `user_version` を読み直す。
    /// 0 のままなら 001_init.sql を流し、1 なら何もしない（別の接続が先に作った）。2 以上は error.SchemaTooNew。
    /// 何度呼んでもよい。複数の接続から同時に呼んでもよい（ロックが取れなければ error.Busy）。
    pub fn ensureSchema(self: *Store) !void {
        // すでに現在の版なら、書き込みロックを取らずに終える（hook は毎回呼ぶ。spec §5.2）。
        // journal_mode は DB のファイルに残るので、作ったときに一度 WAL にすればよい。
        switch (try self.queryInt("PRAGMA user_version")) {
            0 => {},
            1 => return,
            else => return error.SchemaTooNew,
        }

        // journal_mode はトランザクションの中では変えられない。
        try self.exec("PRAGMA journal_mode=WAL");

        try self.begin();
        errdefer self.rollback();
        switch (try self.queryInt("PRAGMA user_version")) {
            0 => try self.exec(@embedFile("init_sql")),
            1 => {},
            else => return error.SchemaTooNew,
        }
        try self.commit();
    }

    /// events に 1 行追記する。origin は `local`、source は `hook`。
    /// BEGIN IMMEDIATE の短いトランザクションで書く。ロックが取れなければ error.Busy。
    pub fn insertEvent(self: *Store, row: EventRow) !void {
        try self.begin();
        errdefer self.rollback();
        {
            var stmt = try Stmt.prepare(self.db,
                \\INSERT INTO events (received_at, origin, source, session_id, event, cwd, transcript_path,
                \\    tool_name, notification_type, model, disable_1m, session_start_source, agent_id)
                \\VALUES (?1, 'local', 'hook', ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)
            );
            defer stmt.deinit();
            try stmt.bindInt(1, row.received_at);
            try stmt.bindText(2, row.session_id);
            try stmt.bindText(3, row.event);
            try stmt.bindText(4, row.cwd);
            try stmt.bindText(5, row.transcript_path);
            try stmt.bindText(6, row.tool_name);
            try stmt.bindText(7, row.notification_type);
            try stmt.bindText(8, row.model);
            try stmt.bindInt(9, if (row.disable_1m) |d| @intFromBool(d) else null);
            try stmt.bindText(10, row.session_start_source);
            try stmt.bindText(11, row.agent_id);
            _ = try stmt.step();
        }
        try self.commit();
    }

    /// seq より後のイベントを、seq の昇順で最大 limit 件返す。文字列は arena で確保する。
    pub fn eventsAfter(self: *Store, arena: std.mem.Allocator, seq: i64, limit: u32) ![]StoredEvent {
        var stmt = try Stmt.prepare(self.db,
            \\SELECT seq, received_at, session_id, event, cwd, transcript_path, tool_name,
            \\    notification_type, model, disable_1m, session_start_source, agent_id
            \\FROM events WHERE seq > ?1 ORDER BY seq LIMIT ?2
        );
        defer stmt.deinit();
        try stmt.bindInt(1, seq);
        try stmt.bindInt(2, limit);

        var events: std.ArrayList(StoredEvent) = .empty;
        while (try stmt.step()) {
            try events.append(arena, .{
                .seq = stmt.int(0),
                .row = .{
                    .received_at = stmt.int(1),
                    .session_id = try stmt.text(arena, 2),
                    .event = try stmt.text(arena, 3),
                    .cwd = try stmt.optText(arena, 4),
                    .transcript_path = try stmt.optText(arena, 5),
                    .tool_name = try stmt.optText(arena, 6),
                    .notification_type = try stmt.optText(arena, 7),
                    .model = try stmt.optText(arena, 8),
                    .disable_1m = if (stmt.optInt(9)) |d| d != 0 else null,
                    .session_start_source = try stmt.optText(arena, 10),
                    .agent_id = try stmt.optText(arena, 11),
                },
            });
        }
        return events.toOwnedSlice(arena);
    }

    /// 最後の heartbeat から now までの経過（ms）。heartbeat が記録されていなければ null。
    pub fn heartbeatAge(self: *Store, now: i64) !?i64 {
        var stmt = try Stmt.prepare(self.db, "SELECT daemon_heartbeat_at FROM monitor_state WHERE id = 1");
        defer stmt.deinit();
        if (!try stmt.step()) return null;
        const at = stmt.optInt(0) orelse return null;
        return now - at;
    }

    /// session_id の行を、row の値で丸ごと置き換える（なければ追加する）。row の null は NULL として書く。
    pub fn upsertSession(self: *Store, row: SessionRow) !void {
        // REPLACE は古い行を消してから入れるので、row にない値が古い行から残ることはない。
        var stmt = try Stmt.prepare(self.db, "INSERT OR REPLACE INTO sessions (" ++ session_columns ++
            ") VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16, ?17, ?18, ?19, ?20, ?21, ?22)");
        defer stmt.deinit();
        try stmt.bindText(1, row.session_id);
        try stmt.bindEnum(2, row.origin);
        try stmt.bindInt(3, row.pid);
        try stmt.bindText(4, row.proc_start);
        try stmt.bindText(5, row.name);
        try stmt.bindText(6, row.display_name);
        try stmt.bindText(7, row.cwd);
        try stmt.bindEnum(8, row.kind);
        try stmt.bindText(9, row.transcript_path);
        try stmt.bindText(10, row.model);
        try stmt.bindInt(11, @intFromBool(row.disable_1m));
        try stmt.bindEnum(12, row.attention);
        try stmt.bindInt(13, row.attention_since);
        try stmt.bindText(14, row.attention_agent_id);
        try stmt.bindInt(15, row.last_event_seq);
        try stmt.bindInt(16, row.last_activity_at);
        try stmt.bindInt(17, row.ended_at);
        try stmt.bindInt(18, row.context_used_tokens);
        try stmt.bindInt(19, row.context_window_tokens);
        try stmt.bindEnum(20, row.context_level);
        try stmt.bindEnum(21, row.window_source);
        try stmt.bindInt(22, row.sort_rank);
        _ = try stmt.step();
    }

    /// session_id の行を消す。行がなくてもエラーにしない。
    pub fn deleteSession(self: *Store, session_id: []const u8) !void {
        var stmt = try Stmt.prepare(self.db, "DELETE FROM sessions WHERE session_id = ?1");
        defer stmt.deinit();
        try stmt.bindText(1, session_id);
        _ = try stmt.step();
    }

    /// sessions の全行。順序は決めない。文字列は arena で確保する。
    pub fn loadSessions(self: *Store, arena: std.mem.Allocator) ![]SessionRow {
        var stmt = try Stmt.prepare(self.db, "SELECT " ++ session_columns ++ " FROM sessions");
        defer stmt.deinit();

        var rows: std.ArrayList(SessionRow) = .empty;
        while (try stmt.step()) {
            try rows.append(arena, .{
                .session_id = try stmt.text(arena, 0),
                .origin = try stmt.enumValue(model.Origin, 1),
                .pid = stmt.optInt(2),
                .proc_start = try stmt.optText(arena, 3),
                .name = try stmt.optText(arena, 4),
                .display_name = try stmt.text(arena, 5),
                .cwd = try stmt.optText(arena, 6),
                .kind = try stmt.enumValue(model.Kind, 7),
                .transcript_path = try stmt.optText(arena, 8),
                .model = try stmt.optText(arena, 9),
                .disable_1m = stmt.int(10) != 0,
                .attention = try stmt.enumValue(model.Attention, 11),
                .attention_since = stmt.int(12),
                .attention_agent_id = try stmt.optText(arena, 13),
                .last_event_seq = stmt.optInt(14),
                .last_activity_at = stmt.int(15),
                .ended_at = stmt.optInt(16),
                .context_used_tokens = stmt.optInt(17),
                .context_window_tokens = stmt.optInt(18),
                .context_level = try stmt.enumValue(model.ContextLevel, 19),
                .window_source = try stmt.enumValue(model.WindowSource, 20),
                .sort_rank = stmt.int(21),
            });
        }
        return rows.toOwnedSlice(arena);
    }

    /// sessions の 22 列（テーブルと SessionRow と同じ順）。upsertSession と loadSessions で共有する。
    const session_columns = "session_id, origin, pid, proc_start, name, display_name, cwd, kind, " ++
        "transcript_path, model, disable_1m, attention, attention_since, attention_agent_id, " ++
        "last_event_seq, last_activity_at, ended_at, context_used_tokens, context_window_tokens, " ++
        "context_level, window_source, sort_rank";

    /// 単一起動ロックを取る（BEGIN IMMEDIATE の中で判定と書き込みを行う）。
    /// - heartbeat がないか、now との差が `monitor_state.daemon_stale_ms` より大きければ、
    ///   pid、proc_start、heartbeat（= now）を書いて true。
    /// - そうでなければ何も書かずに false（差がちょうど daemon_stale_ms なら、まだ生きているとみなす）。
    pub fn tryAcquireDaemonLock(self: *Store, pid: i64, proc_start: ?[]const u8, now: i64) !bool {
        try self.begin();
        errdefer self.rollback();

        // 判定と書き込みを同じトランザクションで行い、2 つの daemon が同時に取らないようにする。
        const held = blk: {
            var stmt = try Stmt.prepare(self.db, "SELECT daemon_heartbeat_at, daemon_stale_ms FROM monitor_state WHERE id = 1");
            defer stmt.deinit();
            if (!try stmt.step()) return error.SqliteFailed;
            const at = stmt.optInt(0) orelse break :blk false;
            // ちょうど daemon_stale_ms なら、まだ生きているとみなす。
            break :blk now - at <= stmt.int(1);
        };
        if (held) {
            self.rollback();
            return false;
        }

        {
            var stmt = try Stmt.prepare(self.db,
                \\UPDATE monitor_state SET daemon_pid = ?1, daemon_proc_start = ?2, daemon_heartbeat_at = ?3 WHERE id = 1
            );
            defer stmt.deinit();
            try stmt.bindInt(1, pid);
            try stmt.bindText(2, proc_start);
            try stmt.bindInt(3, now);
            _ = try stmt.step();
        }
        try self.commit();
        return true;
    }

    /// 記録された daemon_pid が pid なら true（heartbeat の古さは見ない）。書き込みのトランザクションの中でも呼べる。
    pub fn holdsDaemonLock(self: *Store, pid: i64) !bool {
        var stmt = try Stmt.prepare(self.db, "SELECT daemon_pid FROM monitor_state WHERE id = 1");
        defer stmt.deinit();
        if (!try stmt.step()) return error.SqliteFailed;
        const recorded = stmt.optInt(0) orelse return false;
        return recorded == pid;
    }

    /// 記録された daemon_pid が pid のときだけ heartbeat を now にして true。
    /// 別の pid にロックを奪われていたら、何も書かずに false。
    /// heartbeat があり、`now - daemon_heartbeat_at <= daemon_stale_ms` で、`daemon_pid` があれば、その pid と開始時刻（arena で確保）。
    /// なければ null。何も書かない。
    pub fn liveDaemon(self: *Store, arena: std.mem.Allocator, now: i64) !?DaemonOwner {
        var stmt = try Stmt.prepare(self.db, "SELECT daemon_pid, daemon_proc_start, daemon_heartbeat_at, daemon_stale_ms FROM monitor_state WHERE id = 1");
        defer stmt.deinit();
        if (!try stmt.step()) return error.SqliteFailed;
        const pid = stmt.optInt(0) orelse return null;
        const at = stmt.optInt(2) orelse return null;
        // ちょうど daemon_stale_ms なら、まだ生きているとみなす（tryAcquireDaemonLock と同じ境界）。
        if (now - at > stmt.int(3)) return null;
        return .{ .pid = pid, .proc_start = try stmt.optText(arena, 1) };
    }

    /// 止める印（設計メモ「daemon の停止・再起動」）。1 つのトランザクションで liveDaemon と同じ判定をし、
    /// 動いていれば daemon_pid、daemon_proc_start、daemon_heartbeat_at を NULL にして、元の持ち主を返す。
    /// daemon の次の heartbeat は pid が合わずに失敗し、daemon は自分で終わる。動いていなければ何も書かずに null。
    pub fn requestDaemonStop(self: *Store, arena: std.mem.Allocator, now: i64) !?DaemonOwner {
        try self.begin();
        errdefer self.rollback();

        const owner = try self.liveDaemon(arena, now) orelse {
            self.rollback();
            return null;
        };
        {
            var stmt = try Stmt.prepare(self.db, "UPDATE monitor_state SET daemon_pid = NULL, daemon_proc_start = NULL, daemon_heartbeat_at = NULL WHERE id = 1");
            defer stmt.deinit();
            _ = try stmt.step();
        }
        try self.commit();
        return owner;
    }

    pub fn heartbeat(self: *Store, pid: i64, now: i64) !bool {
        var stmt = try Stmt.prepare(self.db, "UPDATE monitor_state SET daemon_heartbeat_at = ?2 WHERE id = 1 AND daemon_pid = ?1");
        defer stmt.deinit();
        try stmt.bindInt(1, pid);
        try stmt.bindInt(2, now);
        _ = try stmt.step();
        return c.sqlite3_changes(self.db) == 1;
    }

    /// daemon が処理し終えた最後の seq。一度も処理していなければ 0。
    pub fn lastProcessedSeq(self: *Store) !i64 {
        return self.queryInt("SELECT last_processed_seq FROM monitor_state WHERE id = 1");
    }

    /// last_processed_seq を seq にする。last_hook_at が null でなければ、それを記録して hooks_seen = 1 にする。
    /// null のときは、前に記録した last_hook_at と hooks_seen を変えない。
    pub fn markProcessed(self: *Store, seq: i64, last_hook_at: ?i64) !void {
        if (last_hook_at) |at| {
            var stmt = try Stmt.prepare(self.db, "UPDATE monitor_state SET last_processed_seq = ?1, last_hook_at = ?2, hooks_seen = 1 WHERE id = 1");
            defer stmt.deinit();
            try stmt.bindInt(1, seq);
            try stmt.bindInt(2, at);
            _ = try stmt.step();
        } else {
            var stmt = try Stmt.prepare(self.db, "UPDATE monitor_state SET last_processed_seq = ?1 WHERE id = 1");
            defer stmt.deinit();
            try stmt.bindInt(1, seq);
            _ = try stmt.step();
        }
    }

    /// 処理済み（seq が processed_seq 以下）で、received_at が older_than より前のイベントを消す。
    /// received_at がちょうど older_than のものは残す。
    pub fn pruneEvents(self: *Store, processed_seq: i64, older_than: i64) !void {
        var stmt = try Stmt.prepare(self.db, "DELETE FROM events WHERE seq <= ?1 AND received_at < ?2");
        defer stmt.deinit();
        try stmt.bindInt(1, processed_seq);
        try stmt.bindInt(2, older_than);
        _ = try stmt.step();
    }

    /// WAL を DB に書き戻し、WAL ファイルを 0 バイトにする（TRUNCATE）。読み手がいて終わらなければ error.Busy。
    pub fn checkpoint(self: *Store) !void {
        try returnErrorIfNeeded(c.sqlite3_wal_checkpoint_v2(self.db, null, c.SQLITE_CHECKPOINT_TRUNCATE, null, null));
    }

    /// 公開 VIEW の v_sessions を、sort_rank の昇順（同じなら session_id の昇順）で読む。read_only の接続でも使える。
    pub fn listSessionViews(self: *Store, arena: std.mem.Allocator) ![]SessionView {
        var stmt = try Stmt.prepare(self.db, "SELECT session_id, display_name, attention, context_ratio, window_source, sort_rank FROM v_sessions ORDER BY sort_rank, session_id");
        defer stmt.deinit();
        var views: std.ArrayList(SessionView) = .empty;
        while (try stmt.step()) {
            try views.append(arena, .{
                .session_id = try stmt.text(arena, 0),
                .display_name = try stmt.text(arena, 1),
                .attention = try stmt.enumValue(model.Attention, 2),
                .context_ratio = stmt.optReal(3),
                .window_source = try stmt.enumValue(model.WindowSource, 4),
                .sort_rank = stmt.int(5),
            });
        }
        return views.items;
    }

    /// v_monitor の daemon_alive、daemon_heartbeat_at、hooks_seen と、monitor_state.last_hook_at。read_only の接続でも使える。
    pub fn monitorView(self: *Store) !MonitorView {
        var stmt = try Stmt.prepare(self.db, "SELECT v.daemon_alive, v.daemon_heartbeat_at, v.hooks_seen, m.last_hook_at FROM v_monitor AS v, monitor_state AS m");
        defer stmt.deinit();
        if (!try stmt.step()) return error.SqliteFailed;
        return .{
            .daemon_alive = stmt.int(0) == 1,
            .daemon_heartbeat_at = stmt.optInt(1),
            .hooks_seen = stmt.int(2) == 1,
            .last_hook_at = stmt.optInt(3),
        };
    }

    /// v_monitor の daemon_alive だけを読む（公開 VIEW だけを読む `cc-ran status` 用。spec §5.2）。read_only の接続でも使える。
    pub fn daemonAlive(self: *Store) !bool {
        var stmt = try Stmt.prepare(self.db, "SELECT daemon_alive FROM v_monitor");
        defer stmt.deinit();
        if (!try stmt.step()) return error.SqliteFailed;
        return stmt.int(0) == 1;
    }

    /// BEGIN IMMEDIATE。ロックが取れなければ error.Busy。
    pub fn begin(self: *Store) !void {
        try self.exec("BEGIN IMMEDIATE");
    }

    pub fn commit(self: *Store) !void {
        try self.exec("COMMIT");
    }

    /// ROLLBACK。失敗しても何もしない（エラーの後始末で呼ぶため）。
    pub fn rollback(self: *Store) void {
        self.exec("ROLLBACK") catch {};
    }
};
