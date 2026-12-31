//! store のテスト。すべて一時ディレクトリの実ファイルの DB を使う。
//! 結果の確かめには、Store とは別の生の SQLite 接続（Raw）で VIEW やテーブルを直接読む。

const std = @import("std");
const cc_ran = @import("cc_ran");
const support = @import("support.zig");

const c = cc_ran.sqlite_c;
const Store = cc_ran.store.Store;
const SessionRow = cc_ran.store.SessionRow;
const EventRow = cc_ran.model.EventRow;

// ---------------------------------------------------------------------------
// テスト用の道具
// ---------------------------------------------------------------------------

/// 一時ディレクトリの中の `cc-ran.db`。sub_dir を渡すと、その下に置く。
const TestDb = struct {
    tmp: std.testing.TmpDir,
    path: [:0]u8,

    fn init(sub_dir: ?[]const u8) !TestDb {
        var tmp = std.testing.tmpDir(.{});
        errdefer tmp.cleanup();
        if (sub_dir) |dir| try tmp.dir.createDirPath(std.testing.io, dir);
        const path = if (sub_dir) |dir|
            try std.fmt.allocPrintSentinel(std.testing.allocator, ".zig-cache/tmp/{s}/{s}/cc-ran.db", .{ &tmp.sub_path, dir }, 0)
        else
            try std.fmt.allocPrintSentinel(std.testing.allocator, ".zig-cache/tmp/{s}/cc-ran.db", .{&tmp.sub_path}, 0);
        return .{ .tmp = tmp, .path = path };
    }

    fn deinit(self: *TestDb) void {
        std.testing.allocator.free(self.path);
        self.tmp.cleanup();
    }

    fn open(self: *const TestDb, mode: Store.Mode) !Store {
        return Store.open(self.path, mode, 500);
    }

    /// 読み書きで開いてスキーマを適用した Store。
    fn openReady(self: *const TestDb) !Store {
        var store = try self.open(.read_write_create);
        errdefer store.close();
        try store.ensureSchema();
        return store;
    }

    fn raw(self: *const TestDb) !Raw {
        return Raw.open(self.path);
    }

    /// `cc-ran.db-wal` のバイト数。
    fn walSize(self: *const TestDb) !u64 {
        const stat = try self.tmp.dir.statFile(std.testing.io, "cc-ran.db-wal", .{});
        return stat.size;
    }
};

/// Store を通さない、生の SQLite 接続。
const Raw = struct {
    db: ?*c.sqlite3,

    fn open(path: [:0]const u8) !Raw {
        var db: ?*c.sqlite3 = null;
        const flags = c.SQLITE_OPEN_READWRITE | c.SQLITE_OPEN_CREATE;
        if (c.sqlite3_open_v2(path, &db, flags, null) != c.SQLITE_OK) {
            _ = c.sqlite3_close_v2(db);
            return error.RawOpenFailed;
        }
        _ = c.sqlite3_busy_timeout(db, 1000);
        return .{ .db = db };
    }

    fn close(self: *Raw) void {
        _ = c.sqlite3_close_v2(self.db);
    }

    /// SQL を実行して、SQLite の結果コードを返す。
    fn exec(self: *Raw, sql: [:0]const u8) c_int {
        return c.sqlite3_exec(self.db, sql, null, null, null);
    }

    fn mustExec(self: *Raw, sql: [:0]const u8) !void {
        try std.testing.expectEqual(c.SQLITE_OK, self.exec(sql));
    }

    fn prepare(self: *Raw, sql: []const u8) !?*c.sqlite3_stmt {
        var stmt: ?*c.sqlite3_stmt = null;
        if (c.sqlite3_prepare_v2(self.db, sql.ptr, @intCast(sql.len), &stmt, null) != c.SQLITE_OK) {
            std.debug.print("prepare failed: {s}\n", .{c.sqlite3_errmsg(self.db)});
            return error.RawPrepareFailed;
        }
        return stmt;
    }

    /// 1 行目の 1 列目を整数で返す。NULL なら null。行がなければ error.NoRow。
    fn int(self: *Raw, sql: []const u8) !?i64 {
        const stmt = try self.prepare(sql);
        defer _ = c.sqlite3_finalize(stmt);
        if (c.sqlite3_step(stmt) != c.SQLITE_ROW) return error.NoRow;
        if (c.sqlite3_column_type(stmt, 0) == c.SQLITE_NULL) return null;
        return c.sqlite3_column_int64(stmt, 0);
    }

    /// 1 行目の 1 列目を実数で返す。NULL なら null。
    fn real(self: *Raw, sql: []const u8) !?f64 {
        const stmt = try self.prepare(sql);
        defer _ = c.sqlite3_finalize(stmt);
        if (c.sqlite3_step(stmt) != c.SQLITE_ROW) return error.NoRow;
        if (c.sqlite3_column_type(stmt, 0) == c.SQLITE_NULL) return null;
        return c.sqlite3_column_double(stmt, 0);
    }

    /// 全行の 1 列目を文字列で返す（NULL は "<null>"）。
    fn texts(self: *Raw, arena: std.mem.Allocator, sql: []const u8) ![]const []const u8 {
        const stmt = try self.prepare(sql);
        defer _ = c.sqlite3_finalize(stmt);
        var list: std.ArrayList([]const u8) = .empty;
        while (c.sqlite3_step(stmt) == c.SQLITE_ROW) {
            const value = c.sqlite3_column_text(stmt, 0) orelse {
                try list.append(arena, "<null>");
                continue;
            };
            const len: usize = @intCast(c.sqlite3_column_bytes(stmt, 0));
            try list.append(arena, try arena.dupe(u8, value[0..len]));
        }
        return list.items;
    }

    /// 1 行目の 1 列目を文字列で返す。NULL なら null。
    fn text(self: *Raw, arena: std.mem.Allocator, sql: []const u8) !?[]const u8 {
        const all = try self.texts(arena, sql);
        if (all.len == 0) return error.NoRow;
        return if (std.mem.eql(u8, all[0], "<null>")) null else all[0];
    }
};

/// 許可リストのすべての項目を埋めたイベント（日本語の cwd を含む）。
fn fullEvent(received_at: i64) EventRow {
    return .{
        .received_at = received_at,
        .session_id = "sess-全項目",
        .event = "PreToolUse",
        .cwd = "C:\\Users\\デモ\\プロジェクト",
        .transcript_path = "C:\\Users\\デモ\\.claude\\projects\\p\\t.jsonl",
        .tool_name = "Bash",
        .notification_type = "permission_prompt",
        .model = "claude-opus-5-5",
        .disable_1m = true,
        .session_start_source = "compact",
        .agent_id = "agent-1",
    };
}

/// 必須の項目だけのイベント。
fn minimalEvent(received_at: i64, session_id: []const u8) EventRow {
    return .{ .received_at = received_at, .session_id = session_id, .event = "Stop" };
}

/// すべての列を、既定値と違う値で埋めたセッション。
fn fullSession(session_id: []const u8) SessionRow {
    return .{
        .session_id = session_id,
        .origin = .cloud,
        .pid = 4242,
        .proc_start = "133000000000000000",
        .name = "名前付き",
        .display_name = "表示名",
        .cwd = "/Users/デモ/プロジェクト",
        .kind = .interactive,
        .transcript_path = "/Users/デモ/.claude/projects/p/t.jsonl",
        .model = "claude-opus-5-5",
        .disable_1m = true,
        .attention = .needs_permission,
        .attention_since = 1_000,
        .attention_agent_id = "agent-7",
        .last_event_seq = 12,
        .last_activity_at = 2_000,
        .ended_at = 3_000,
        .context_used_tokens = 250,
        .context_window_tokens = 1_000,
        .context_level = .warn,
        .window_source = .observed,
        .sort_rank = 3,
    };
}

/// 必須の列だけのセッション（他は既定値）。
fn minimalSession(session_id: []const u8) SessionRow {
    return .{
        .session_id = session_id,
        .display_name = "min",
        .attention = .idle,
        .attention_since = 10,
        .last_activity_at = 20,
        .sort_rank = 0,
    };
}

fn findSession(rows: []const SessionRow, session_id: []const u8) ?SessionRow {
    for (rows) |row| {
        if (std.mem.eql(u8, row.session_id, session_id)) return row;
    }
    return null;
}

// ---------------------------------------------------------------------------
// ensureSchema
// ---------------------------------------------------------------------------

test "store.ensureSchema: sets user_version 1 and WAL mode" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var raw = try t.raw();
    defer raw.close();
    try std.testing.expectEqual(@as(?i64, 1), try raw.int("PRAGMA user_version"));
    try std.testing.expectEqualStrings("wal", (try raw.text(arena_state.allocator(), "PRAGMA journal_mode")).?);
}

test "store.ensureSchema: calling it again keeps the data" {
    var t = try TestDb.init(null);
    defer t.deinit();
    {
        var store = try t.openReady();
        defer store.close();
        try store.insertEvent(minimalEvent(1, "s1"));
        try store.ensureSchema();
    }
    var store = try t.openReady();
    defer store.close();

    var raw = try t.raw();
    defer raw.close();
    try std.testing.expectEqual(@as(?i64, 1), try raw.int("SELECT COUNT(*) FROM events"));
    try std.testing.expectEqual(@as(?i64, 1), try raw.int("SELECT COUNT(*) FROM monitor_state"));
}

test "store.ensureSchema: an existing schema needs no write lock" {
    // hook は毎回 ensureSchema を呼ぶ。書き込みロックを待つのは insertEvent の 1 回だけにする（spec §5.2）。
    var t = try TestDb.init(null);
    defer t.deinit();
    {
        var ready = try t.openReady();
        ready.close();
    }
    var raw = try t.raw();
    defer raw.close();
    try raw.mustExec("BEGIN IMMEDIATE");
    defer _ = raw.exec("ROLLBACK");

    // busy_timeout 0：ロックを待つ処理があれば、すぐに Busy になる。
    var store = try Store.open(t.path, .read_write_create, 0);
    defer store.close();
    try store.ensureSchema();
}

test "store.ensureSchema: a schema newer than this version is refused" {
    var t = try TestDb.init(null);
    defer t.deinit();
    {
        var raw = try t.raw();
        defer raw.close();
        try raw.mustExec("PRAGMA user_version = 2");
    }
    var store = try t.open(.read_write_create);
    defer store.close();
    try std.testing.expectError(error.SchemaTooNew, store.ensureSchema());
}

test "store.ensureSchema: the views match contracts/schema/columns.json" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const json = try support.readContract(arena, "schema/columns.json");
    const views = (try std.json.parseFromSliceLeaky(std.json.Value, arena, json, .{})).object.get("views").?.object;

    var raw = try t.raw();
    defer raw.close();
    for ([_][]const u8{ "v_sessions", "v_monitor" }) |view| {
        var expected: std.ArrayList([]const u8) = .empty;
        for (views.get(view).?.array.items) |column| {
            try expected.append(arena, column.object.get("name").?.string);
        }
        const sql = try std.fmt.allocPrint(arena, "SELECT name FROM pragma_table_info('{s}') ORDER BY cid", .{view});
        const actual = try raw.texts(arena, sql);
        try std.testing.expectEqualDeep(@as([]const []const u8, expected.items), actual);
    }
}

// ---------------------------------------------------------------------------
// open
// ---------------------------------------------------------------------------

test "store.open: a database path with Japanese characters works" {
    var t = try TestDb.init("データ/キャッシュ");
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();
    try store.insertEvent(minimalEvent(1, "s1"));

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const events = try store.eventsAfter(arena_state.allocator(), 0, 10);
    try std.testing.expectEqual(@as(usize, 1), events.len);
}

test "store.open: read_only does not create a missing database" {
    var t = try TestDb.init(null);
    defer t.deinit();
    try std.testing.expectError(error.CantOpen, t.open(.read_only));
    try std.testing.expectError(error.FileNotFound, t.tmp.dir.statFile(std.testing.io, "cc-ran.db", .{}));
}

test "store.open: read_only can read but writing fails" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var writer = try t.openReady();
    defer writer.close();
    try writer.insertEvent(minimalEvent(1, "s1"));

    var reader = try t.open(.read_only);
    defer reader.close();
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    try std.testing.expectEqual(@as(usize, 1), (try reader.eventsAfter(arena_state.allocator(), 0, 10)).len);
    try std.testing.expectError(error.ReadOnly, reader.insertEvent(minimalEvent(2, "s1")));
}

// ---------------------------------------------------------------------------
// insertEvent と eventsAfter
// ---------------------------------------------------------------------------

test "store.insertEvent: every allowed field round-trips" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();
    try store.insertEvent(fullEvent(1_234));

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const events = try store.eventsAfter(arena_state.allocator(), 0, 10);
    try std.testing.expectEqual(@as(usize, 1), events.len);
    try std.testing.expect(events[0].seq > 0);
    try std.testing.expectEqualDeep(fullEvent(1_234), events[0].row);
}

test "store.insertEvent: missing fields round-trip as null" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();
    try store.insertEvent(minimalEvent(5, "s1"));

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const events = try store.eventsAfter(arena_state.allocator(), 0, 10);
    try std.testing.expectEqual(@as(usize, 1), events.len);
    try std.testing.expectEqualDeep(minimalEvent(5, "s1"), events[0].row);
}

test "store.insertEvent: disable_1m false is stored as 0, not NULL" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();
    var row = minimalEvent(1, "s1");
    row.disable_1m = false;
    try store.insertEvent(row);

    var raw = try t.raw();
    defer raw.close();
    try std.testing.expectEqual(@as(?i64, 0), try raw.int("SELECT disable_1m FROM events"));

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const events = try store.eventsAfter(arena_state.allocator(), 0, 10);
    try std.testing.expectEqual(@as(?bool, false), events[0].row.disable_1m);
}

test "store.insertEvent: origin is local and source is hook" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();
    try store.insertEvent(minimalEvent(1, "s1"));

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var raw = try t.raw();
    defer raw.close();
    try std.testing.expectEqualStrings("local", (try raw.text(arena, "SELECT origin FROM events")).?);
    try std.testing.expectEqualStrings("hook", (try raw.text(arena, "SELECT source FROM events")).?);
}

test "store.eventsAfter: rows after seq come in ascending order, up to limit" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();
    for (1..6) |i| try store.insertEvent(minimalEvent(@intCast(i), "s1"));

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const first = try store.eventsAfter(arena, 0, 3);
    try std.testing.expectEqual(@as(usize, 3), first.len);
    for (first, 1..) |event, i| try std.testing.expectEqual(@as(i64, @intCast(i)), event.row.received_at);
    try std.testing.expect(first[0].seq < first[1].seq and first[1].seq < first[2].seq);

    const rest = try store.eventsAfter(arena, first[2].seq, 10);
    try std.testing.expectEqual(@as(usize, 2), rest.len);
    try std.testing.expectEqual(@as(i64, 4), rest[0].row.received_at);
    try std.testing.expectEqual(@as(i64, 5), rest[1].row.received_at);

    try std.testing.expectEqual(@as(usize, 0), (try store.eventsAfter(arena, rest[1].seq, 10)).len);
}

test "store.eventsAfter: strings stay valid after the store is closed" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    const events = blk: {
        var store = try t.openReady();
        defer store.close();
        try store.insertEvent(fullEvent(1));
        try store.insertEvent(fullEvent(2));
        break :blk try store.eventsAfter(arena_state.allocator(), 0, 10);
    };
    try std.testing.expectEqual(@as(usize, 2), events.len);
    try std.testing.expectEqualDeep(fullEvent(1), events[0].row);
    try std.testing.expectEqualDeep(fullEvent(2), events[1].row);
}

// ---------------------------------------------------------------------------
// sessions
// ---------------------------------------------------------------------------

test "store.upsertSession: every column round-trips through loadSessions" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();
    try store.upsertSession(fullSession("sess-1"));

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const rows = try store.loadSessions(arena_state.allocator());
    try std.testing.expectEqual(@as(usize, 1), rows.len);
    try std.testing.expectEqualDeep(fullSession("sess-1"), rows[0]);
}

test "store.upsertSession: null columns and defaults round-trip" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();
    try store.upsertSession(minimalSession("sess-1"));

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const rows = try store.loadSessions(arena_state.allocator());
    try std.testing.expectEqual(@as(usize, 1), rows.len);
    try std.testing.expectEqualDeep(minimalSession("sess-1"), rows[0]);
}

test "store.upsertSession: a second upsert replaces the whole row" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();
    try store.upsertSession(fullSession("sess-1"));
    var updated = minimalSession("sess-1");
    updated.attention = .working;
    updated.pid = 77;
    try store.upsertSession(updated);

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const rows = try store.loadSessions(arena_state.allocator());
    try std.testing.expectEqual(@as(usize, 1), rows.len);
    // fullSession の cwd や model は、null で上書きされて消える（混ぜない）。
    try std.testing.expectEqualDeep(updated, rows[0]);
}

test "store.upsertSession: the row appears in v_sessions with context_ratio" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();
    try store.upsertSession(fullSession("sess-1"));
    var failed = minimalSession("sess-2");
    failed.attention = .@"error";
    try store.upsertSession(failed);

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var raw = try t.raw();
    defer raw.close();
    try std.testing.expectEqualStrings("表示名", (try raw.text(arena, "SELECT display_name FROM v_sessions WHERE session_id = 'sess-1'")).?);
    try std.testing.expectEqualStrings("needs_permission", (try raw.text(arena, "SELECT attention FROM v_sessions WHERE session_id = 'sess-1'")).?);
    try std.testing.expectEqualStrings("cloud", (try raw.text(arena, "SELECT origin FROM v_sessions WHERE session_id = 'sess-1'")).?);
    try std.testing.expectEqualStrings("observed", (try raw.text(arena, "SELECT window_source FROM v_sessions WHERE session_id = 'sess-1'")).?);
    try std.testing.expectEqual(@as(?f64, 0.25), try raw.real("SELECT context_ratio FROM v_sessions WHERE session_id = 'sess-1'"));
    try std.testing.expectEqualStrings("error", (try raw.text(arena, "SELECT attention FROM v_sessions WHERE session_id = 'sess-2'")).?);
    try std.testing.expectEqual(@as(?f64, null), try raw.real("SELECT context_ratio FROM v_sessions WHERE session_id = 'sess-2'"));
}

test "store.deleteSession: removes only that row, and a missing id is not an error" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();
    try store.upsertSession(minimalSession("keep"));
    try store.upsertSession(minimalSession("drop"));
    try store.deleteSession("drop");
    try store.deleteSession("never-existed");

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const rows = try store.loadSessions(arena_state.allocator());
    try std.testing.expectEqual(@as(usize, 1), rows.len);
    try std.testing.expectEqualStrings("keep", rows[0].session_id);

    var raw = try t.raw();
    defer raw.close();
    try std.testing.expectEqual(@as(?i64, 1), try raw.int("SELECT COUNT(*) FROM v_sessions"));
}

test "store.sessions: an invalid enum value is rejected before it reaches the view" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();

    var raw = try t.raw();
    defer raw.close();
    const rc = raw.exec(
        \\INSERT INTO sessions (session_id, display_name, attention, attention_since, last_activity_at, sort_rank)
        \\VALUES ('bad', 'bad', 'bogus', 0, 0, 0)
    );
    try std.testing.expectEqual(c.SQLITE_CONSTRAINT, rc);
    try std.testing.expectEqual(@as(?i64, 0), try raw.int("SELECT COUNT(*) FROM v_sessions"));
}

// ---------------------------------------------------------------------------
// 単一起動ロックと heartbeat
// ---------------------------------------------------------------------------

const t0: i64 = 1_800_000_000_000;

test "store.tryAcquireDaemonLock: an empty lock is acquired and recorded" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();
    try std.testing.expect(try store.tryAcquireDaemonLock(100, "start-A", t0));

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var raw = try t.raw();
    defer raw.close();
    try std.testing.expectEqual(@as(?i64, 100), try raw.int("SELECT daemon_pid FROM monitor_state"));
    try std.testing.expectEqualStrings("start-A", (try raw.text(arena_state.allocator(), "SELECT daemon_proc_start FROM monitor_state")).?);
    try std.testing.expectEqual(@as(?i64, t0), try raw.int("SELECT daemon_heartbeat_at FROM monitor_state"));
}

test "store.tryAcquireDaemonLock: a heartbeat exactly 10 seconds old keeps another pid out" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();
    try std.testing.expect(try store.tryAcquireDaemonLock(100, "start-A", t0));
    try std.testing.expect(!try store.tryAcquireDaemonLock(200, "start-B", t0 + 10_000));

    var raw = try t.raw();
    defer raw.close();
    try std.testing.expectEqual(@as(?i64, 100), try raw.int("SELECT daemon_pid FROM monitor_state"));
    try std.testing.expectEqual(@as(?i64, t0), try raw.int("SELECT daemon_heartbeat_at FROM monitor_state"));
}

test "store.tryAcquireDaemonLock: a heartbeat older than 10 seconds is taken over" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();
    try std.testing.expect(try store.tryAcquireDaemonLock(100, "start-A", t0));
    try std.testing.expect(try store.tryAcquireDaemonLock(200, null, t0 + 10_001));

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var raw = try t.raw();
    defer raw.close();
    try std.testing.expectEqual(@as(?i64, 200), try raw.int("SELECT daemon_pid FROM monitor_state"));
    try std.testing.expectEqual(@as(?[]const u8, null), try raw.text(arena_state.allocator(), "SELECT daemon_proc_start FROM monitor_state"));
    try std.testing.expectEqual(@as(?i64, t0 + 10_001), try raw.int("SELECT daemon_heartbeat_at FROM monitor_state"));
}

test "store.tryAcquireDaemonLock: the limit comes from daemon_stale_ms" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();
    {
        var raw = try t.raw();
        defer raw.close();
        try raw.mustExec("UPDATE monitor_state SET daemon_stale_ms = 3000");
    }
    try std.testing.expect(try store.tryAcquireDaemonLock(100, null, t0));
    try std.testing.expect(!try store.tryAcquireDaemonLock(200, null, t0 + 3_000));
    try std.testing.expect(try store.tryAcquireDaemonLock(200, null, t0 + 3_001));
}

test "store.heartbeat: true while the lock is held, false after it is taken over" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();
    try std.testing.expect(try store.tryAcquireDaemonLock(100, null, t0));
    try std.testing.expect(try store.heartbeat(100, t0 + 2_000));

    var raw = try t.raw();
    defer raw.close();
    try std.testing.expectEqual(@as(?i64, t0 + 2_000), try raw.int("SELECT daemon_heartbeat_at FROM monitor_state"));

    const taken_at = t0 + 2_000 + 10_001;
    try std.testing.expect(try store.tryAcquireDaemonLock(200, null, taken_at));
    try std.testing.expect(!try store.heartbeat(100, taken_at + 1));
    try std.testing.expectEqual(@as(?i64, 200), try raw.int("SELECT daemon_pid FROM monitor_state"));
    try std.testing.expectEqual(@as(?i64, taken_at), try raw.int("SELECT daemon_heartbeat_at FROM monitor_state"));
}

test "store.holdsDaemonLock: true only for the pid that holds the lock" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();
    try std.testing.expect(!try store.holdsDaemonLock(100));

    try std.testing.expect(try store.tryAcquireDaemonLock(100, null, t0));
    try std.testing.expect(try store.holdsDaemonLock(100));
    try std.testing.expect(!try store.holdsDaemonLock(200));

    // heartbeat の古さは見ない（それは tryAcquireDaemonLock と heartbeat の役目）。
    try std.testing.expect(try store.holdsDaemonLock(100));

    try std.testing.expect(try store.tryAcquireDaemonLock(200, null, t0 + 10_001));
    try std.testing.expect(!try store.holdsDaemonLock(100));
    try std.testing.expect(try store.holdsDaemonLock(200));
}

test "store.holdsDaemonLock: works inside a write transaction" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();
    try std.testing.expect(try store.tryAcquireDaemonLock(100, null, t0));
    try store.begin();
    defer store.rollback();
    try std.testing.expect(try store.holdsDaemonLock(100));
}

test "store.heartbeatAge: null without a heartbeat, otherwise the difference" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();
    try std.testing.expectEqual(@as(?i64, null), try store.heartbeatAge(t0));
    try std.testing.expect(try store.tryAcquireDaemonLock(100, null, t0));
    try std.testing.expectEqual(@as(?i64, 3_000), try store.heartbeatAge(t0 + 3_000));
}

// ---------------------------------------------------------------------------
// 処理の進み具合と削除
// ---------------------------------------------------------------------------

test "store.lastProcessedSeq: starts at 0 and follows markProcessed" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();
    try std.testing.expectEqual(@as(i64, 0), try store.lastProcessedSeq());
    try store.markProcessed(7, null);
    try std.testing.expectEqual(@as(i64, 7), try store.lastProcessedSeq());
}

test "store.markProcessed: last_hook_at sets hooks_seen, which survives pruning" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();

    var raw = try t.raw();
    defer raw.close();
    try std.testing.expectEqual(@as(?i64, 0), try raw.int("SELECT hooks_seen FROM v_monitor"));

    try store.insertEvent(minimalEvent(1_000, "s1"));
    try std.testing.expectEqual(@as(?i64, 1), try raw.int("SELECT hooks_seen FROM v_monitor"));

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const seq = (try store.eventsAfter(arena_state.allocator(), 0, 10))[0].seq;
    try store.markProcessed(seq, 1_000);
    try store.pruneEvents(seq, 2_000);

    try std.testing.expectEqual(@as(?i64, 0), try raw.int("SELECT COUNT(*) FROM events"));
    try std.testing.expectEqual(@as(?i64, 1), try raw.int("SELECT hooks_seen FROM v_monitor"));
    try std.testing.expectEqual(@as(?i64, 1_000), try raw.int("SELECT last_hook_at FROM monitor_state"));
}

test "store.markProcessed: without last_hook_at, hooks_seen does not stick" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();
    try store.insertEvent(minimalEvent(1_000, "s1"));

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const seq = (try store.eventsAfter(arena_state.allocator(), 0, 10))[0].seq;
    try store.markProcessed(seq, null);
    try store.pruneEvents(seq, 2_000);

    var raw = try t.raw();
    defer raw.close();
    try std.testing.expectEqual(@as(?i64, 0), try raw.int("SELECT hooks_seen FROM v_monitor"));
    try std.testing.expectEqual(@as(?i64, null), try raw.int("SELECT last_hook_at FROM monitor_state"));
}

test "store.markProcessed: a null last_hook_at keeps the previous one" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();
    try store.markProcessed(1, 500);
    try store.markProcessed(2, null);

    var raw = try t.raw();
    defer raw.close();
    try std.testing.expectEqual(@as(?i64, 500), try raw.int("SELECT last_hook_at FROM monitor_state"));
    try std.testing.expectEqual(@as(?i64, 1), try raw.int("SELECT hooks_seen FROM monitor_state"));
    try std.testing.expectEqual(@as(i64, 2), try store.lastProcessedSeq());
}

test "store.pruneEvents: removes only processed rows older than the cutoff" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();
    // received_at：処理済みの 3 件は 100、200、300。未処理の 1 件は 50（古いが未処理）。
    for ([_]i64{ 100, 200, 300, 50 }) |received_at| try store.insertEvent(minimalEvent(received_at, "s1"));

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const before = try store.eventsAfter(arena, 0, 10);
    try store.pruneEvents(before[2].seq, 300);

    const after = try store.eventsAfter(arena, 0, 10);
    try std.testing.expectEqual(@as(usize, 2), after.len);
    try std.testing.expectEqual(@as(i64, 300), after[0].row.received_at);
    try std.testing.expectEqual(@as(i64, 50), after[1].row.received_at);
}

// ---------------------------------------------------------------------------
// checkpoint とトランザクション
// ---------------------------------------------------------------------------

test "store.checkpoint: truncates the WAL file" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();
    for (0..50) |i| try store.insertEvent(fullEvent(@intCast(i)));
    try std.testing.expect(try t.walSize() > 0);

    try store.checkpoint();
    try std.testing.expectEqual(@as(u64, 0), try t.walSize());
}

test "store.begin: rollback discards and commit keeps" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();

    try store.begin();
    try store.upsertSession(minimalSession("discarded"));
    store.rollback();

    try store.begin();
    try store.upsertSession(minimalSession("kept"));
    try store.commit();

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const rows = try store.loadSessions(arena_state.allocator());
    try std.testing.expectEqual(@as(usize, 1), rows.len);
    try std.testing.expectEqualStrings("kept", rows[0].session_id);
}

test "store.begin: another writer holding the lock makes it Busy" {
    var t = try TestDb.init(null);
    defer t.deinit();
    {
        var ready = try t.openReady();
        ready.close();
    }
    var raw = try t.raw();
    defer raw.close();
    try raw.mustExec("BEGIN IMMEDIATE");
    defer _ = raw.exec("ROLLBACK");

    var store = try Store.open(t.path, .read_write_create, 50);
    defer store.close();
    try std.testing.expectError(error.Busy, store.begin());
}

test "store.insertEvent: Busy within 300 ms while another connection holds the write lock" {
    var t = try TestDb.init(null);
    defer t.deinit();
    {
        var ready = try t.openReady();
        ready.close();
    }
    var raw = try t.raw();
    defer raw.close();
    try raw.mustExec("BEGIN IMMEDIATE");

    var store = try Store.open(t.path, .read_write_create, 50);
    defer store.close();
    const io = std.testing.io;
    const started = std.Io.Clock.awake.now(io);
    try std.testing.expectError(error.Busy, store.insertEvent(minimalEvent(1, "s1")));
    const elapsed_ns = started.durationTo(std.Io.Clock.awake.now(io)).toNanoseconds();
    try std.testing.expect(elapsed_ns < 300 * std.time.ns_per_ms);

    // ロックが外れれば書ける（Busy の後も接続は使える）。
    try raw.mustExec("ROLLBACK");
    try store.insertEvent(minimalEvent(2, "s1"));
    try std.testing.expectEqual(@as(?i64, 1), try raw.int("SELECT COUNT(*) FROM events"));
}

// ---------------------------------------------------------------------------
// listSessionViews と monitorView（status と doctor が読むもの）
// ---------------------------------------------------------------------------

fn viewSession(session_id: []const u8, display_name: []const u8, sort_rank: i64) SessionRow {
    var row = minimalSession(session_id);
    row.display_name = display_name;
    row.sort_rank = sort_rank;
    return row;
}

fn realNow() i64 {
    return std.Io.Clock.real.now(std.testing.io).toMilliseconds();
}

test "store.listSessionViews: rows come in sort_rank order, ties by session_id" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();
    try store.upsertSession(viewSession("s-c", "third", 2));
    try store.upsertSession(viewSession("s-b", "second-b", 1));
    try store.upsertSession(viewSession("s-z", "first", 0));
    try store.upsertSession(viewSession("s-a", "second-a", 1));

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const views = try store.listSessionViews(arena_state.allocator());
    try std.testing.expectEqual(@as(usize, 4), views.len);
    const expected = [_][]const u8{ "s-z", "s-a", "s-b", "s-c" };
    for (expected, views) |id, view| try std.testing.expectEqualStrings(id, view.session_id);
    try std.testing.expectEqual(@as(i64, 1), views[1].sort_rank);
    try std.testing.expectEqualStrings("second-a", views[1].display_name);
}

test "store.listSessionViews: attention, context_ratio and window_source come from v_sessions" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();
    var known = viewSession("s1", "表示名 テスト", 0);
    known.attention = .needs_permission;
    known.context_used_tokens = 50_000;
    known.context_window_tokens = 200_000;
    known.window_source = .fallback;
    try store.upsertSession(known);
    var unknown = viewSession("s2", "no usage", 1);
    unknown.attention = .@"error";
    unknown.context_window_tokens = 200_000;
    try store.upsertSession(unknown);

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const views = try store.listSessionViews(arena_state.allocator());
    try std.testing.expectEqual(@as(usize, 2), views.len);
    try std.testing.expectEqualStrings("表示名 テスト", views[0].display_name);
    try std.testing.expectEqual(cc_ran.model.Attention.needs_permission, views[0].attention);
    try std.testing.expectEqual(@as(?f64, 0.25), views[0].context_ratio);
    try std.testing.expectEqual(cc_ran.model.WindowSource.fallback, views[0].window_source);
    try std.testing.expectEqual(cc_ran.model.Attention.@"error", views[1].attention);
    try std.testing.expectEqual(@as(?f64, null), views[1].context_ratio);
    try std.testing.expectEqual(cc_ran.model.WindowSource.unknown, views[1].window_source);
}

test "store.listSessionViews: works on a read_only connection, and strings outlive it" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var writer = try t.openReady();
    defer writer.close();

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    {
        var reader = try t.open(.read_only);
        defer reader.close();
        try std.testing.expectEqual(@as(usize, 0), (try reader.listSessionViews(arena_state.allocator())).len);
    }
    try writer.upsertSession(viewSession("s1", "読み取り専用", 0));
    var reader = try t.open(.read_only);
    const views = try reader.listSessionViews(arena_state.allocator());
    reader.close();
    try std.testing.expectEqual(@as(usize, 1), views.len);
    try std.testing.expectEqualStrings("s1", views[0].session_id);
    try std.testing.expectEqualStrings("読み取り専用", views[0].display_name);
}

test "store.monitorView: a fresh database has no daemon, no hooks and no last hook" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    store.close();

    var reader = try t.open(.read_only);
    defer reader.close();
    const view = try reader.monitorView();
    try std.testing.expect(!view.daemon_alive);
    try std.testing.expectEqual(@as(?i64, null), view.daemon_heartbeat_at);
    try std.testing.expect(!view.hooks_seen);
    try std.testing.expectEqual(@as(?i64, null), view.last_hook_at);
}

test "store.daemonAlive: follows the heartbeat on a read_only connection" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var writer = try t.openReady();
    defer writer.close();
    var reader = try t.open(.read_only);
    defer reader.close();
    try std.testing.expect(!try reader.daemonAlive());

    const now = realNow();
    try std.testing.expect(try writer.tryAcquireDaemonLock(4242, null, now));
    try std.testing.expect(try reader.daemonAlive());

    // heartbeat が daemon_stale_ms（10 秒）より古くなると、止まっているとみなす。
    try std.testing.expect(try writer.heartbeat(4242, now - 60_000));
    try std.testing.expect(!try reader.daemonAlive());
}

test "store.monitorView: follows the heartbeat, hooks_seen and last_hook_at" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var writer = try t.openReady();
    defer writer.close();
    var reader = try t.open(.read_only);
    defer reader.close();

    const now = realNow();
    try std.testing.expect(try writer.tryAcquireDaemonLock(4242, null, now));
    try writer.insertEvent(minimalEvent(now, "s1"));
    var view = try reader.monitorView();
    try std.testing.expect(view.daemon_alive);
    try std.testing.expectEqual(@as(?i64, now), view.daemon_heartbeat_at);
    try std.testing.expect(view.hooks_seen);
    try std.testing.expectEqual(@as(?i64, null), view.last_hook_at);

    // heartbeat が daemon_stale_ms（10 秒）より古くなると daemon_alive は 0。
    try std.testing.expect(try writer.heartbeat(4242, now - 60_000));
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const seq = (try writer.eventsAfter(arena_state.allocator(), 0, 10))[0].seq;
    try writer.markProcessed(seq, t0);
    view = try reader.monitorView();
    try std.testing.expect(!view.daemon_alive);
    try std.testing.expectEqual(@as(?i64, now - 60_000), view.daemon_heartbeat_at);
    try std.testing.expect(view.hooks_seen);
    try std.testing.expectEqual(@as(?i64, t0), view.last_hook_at);
}

comptime {
    std.testing.refAllDecls(cc_ran.store);
}

// ---------------------------------------------------------------------------
// 止める印（daemon の停止・再起動）
// ---------------------------------------------------------------------------

const DaemonOwner = cc_ran.store.DaemonOwner;

fn expectOwner(expected_pid: i64, expected_start: ?[]const u8, actual: ?DaemonOwner) !void {
    const owner = actual orelse return error.NoOwner;
    try std.testing.expectEqual(expected_pid, owner.pid);
    if (expected_start) |start| {
        try std.testing.expectEqualStrings(start, owner.proc_start orelse return error.NoProcStart);
    } else {
        try std.testing.expectEqual(@as(?[]const u8, null), owner.proc_start);
    }
}

test "store.requestDaemonStop: a live daemon is cleared and returned" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();
    try std.testing.expect(try store.tryAcquireDaemonLock(4242, "t0", t0));

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    try expectOwner(4242, "t0", try store.requestDaemonStop(arena_state.allocator(), t0 + 1_000));

    var raw = try t.raw();
    defer raw.close();
    try std.testing.expectEqual(@as(?i64, null), try raw.int("SELECT daemon_pid FROM monitor_state"));
    try std.testing.expectEqual(@as(?[]const u8, null), try raw.text(arena_state.allocator(), "SELECT daemon_proc_start FROM monitor_state"));
    try std.testing.expectEqual(@as(?i64, null), try raw.int("SELECT daemon_heartbeat_at FROM monitor_state"));
    try std.testing.expectEqual(@as(?i64, 0), try raw.int("SELECT daemon_alive FROM v_monitor"));
}

test "store.requestDaemonStop: the daemon's next heartbeat fails" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();
    try std.testing.expect(try store.tryAcquireDaemonLock(4242, "t0", t0));

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    _ = try store.requestDaemonStop(arena_state.allocator(), t0 + 1_000);

    try std.testing.expect(!try store.heartbeat(4242, t0 + 2_000));
}

test "store.requestDaemonStop: a stale or missing heartbeat changes nothing" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    // heartbeat がない（一度も起動していない）。
    {
        var t = try TestDb.init(null);
        defer t.deinit();
        var store = try t.openReady();
        defer store.close();
        try std.testing.expectEqual(@as(?DaemonOwner, null), try store.requestDaemonStop(arena, t0));
        var raw = try t.raw();
        defer raw.close();
        try std.testing.expectEqual(@as(?i64, null), try raw.int("SELECT daemon_heartbeat_at FROM monitor_state"));
    }

    // heartbeat が daemon_stale_ms（既定 10 秒）より古い。
    {
        var t = try TestDb.init(null);
        defer t.deinit();
        var store = try t.openReady();
        defer store.close();
        try std.testing.expect(try store.tryAcquireDaemonLock(4242, "t0", t0));
        try std.testing.expectEqual(@as(?DaemonOwner, null), try store.requestDaemonStop(arena, t0 + 10_001));
        var raw = try t.raw();
        defer raw.close();
        try std.testing.expectEqual(@as(?i64, 4242), try raw.int("SELECT daemon_pid FROM monitor_state"));
        try std.testing.expectEqual(@as(?i64, t0), try raw.int("SELECT daemon_heartbeat_at FROM monitor_state"));
    }
}

test "store.requestDaemonStop: exactly daemon_stale_ms old still counts as live" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();
    try std.testing.expect(try store.tryAcquireDaemonLock(4242, null, t0));

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    try expectOwner(4242, null, try store.requestDaemonStop(arena_state.allocator(), t0 + 10_000));
}

test "store.liveDaemon: it reports the owner without writing" {
    var t = try TestDb.init(null);
    defer t.deinit();
    var store = try t.openReady();
    defer store.close();

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try std.testing.expectEqual(@as(?DaemonOwner, null), try store.liveDaemon(arena, t0));

    try std.testing.expect(try store.tryAcquireDaemonLock(4242, "t0", t0));
    try expectOwner(4242, "t0", try store.liveDaemon(arena, t0 + 10_000));
    try std.testing.expectEqual(@as(?DaemonOwner, null), try store.liveDaemon(arena, t0 + 10_001));

    var raw = try t.raw();
    defer raw.close();
    try std.testing.expectEqual(@as(?i64, 4242), try raw.int("SELECT daemon_pid FROM monitor_state"));
    try std.testing.expectEqual(@as(?i64, t0), try raw.int("SELECT daemon_heartbeat_at FROM monitor_state"));
}
