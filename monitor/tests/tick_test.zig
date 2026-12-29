//! daemon の tick のテスト。各テストは一時ディレクトリに DB と sessions ディレクトリを作り、
//! イベントを insertEvent で入れ、セッションファイルを書き、tick を呼び、v_sessions（と内部テーブル）を読んで確かめる。
//! プロセスの生存確認は、生きている pid の集合を持つ偽物（FakeProber）に差し替える。

const std = @import("std");
const cc_ran = @import("cc_ran");
const support = @import("support.zig");

const c = cc_ran.sqlite_c;
const tick_mod = cc_ran.tick;
const Store = cc_ran.store.Store;
const EventRow = cc_ran.model.EventRow;
const Config = cc_ran.config.Config;
const ModelTable = cc_ran.context.ModelTable;

const io = std.testing.io;
const t0: i64 = 1_800_000_000_000;
/// Fixture が tick の daemon として取るロックの pid。
const fixture_daemon_pid: i64 = 4_000_001;
const grace_ms: i64 = 300_000;

// ---------------------------------------------------------------------------
// テスト用の道具
// ---------------------------------------------------------------------------

/// 生きているプロセスの集合。値はそのプロセスの procStart（null は「分からない」）。
const FakeProber = struct {
    procs: std.AutoArrayHashMapUnmanaged(i64, ?[]const u8) = .empty,

    fn deinit(self: *FakeProber) void {
        self.procs.deinit(std.testing.allocator);
    }

    fn setAlive(self: *FakeProber, pid: i64, proc_start: ?[]const u8) !void {
        try self.procs.put(std.testing.allocator, pid, proc_start);
    }

    fn kill(self: *FakeProber, pid: i64) void {
        _ = self.procs.swapRemove(pid);
    }

    fn prober(self: *FakeProber) tick_mod.Prober {
        return .{ .ctx = self, .isAlive = isAlive, .processStart = processStart };
    }

    fn isAlive(ctx: *anyopaque, pid: i64) bool {
        const self: *FakeProber = @ptrCast(@alignCast(ctx));
        return self.procs.contains(pid);
    }

    fn processStart(ctx: *anyopaque, gpa: std.mem.Allocator, pid: i64) ?[]u8 {
        const self: *FakeProber = @ptrCast(@alignCast(ctx));
        const start = (self.procs.get(pid) orelse return null) orelse return null;
        return gpa.dupe(u8, start) catch null;
    }
};

/// セッションファイル（`<pid>.json`）の中身。キー名はファイルと同じ camelCase。
const SessionFileSpec = struct {
    pid: i64,
    sessionId: []const u8,
    procStart: ?[]const u8 = null,
    cwd: ?[]const u8 = null,
    name: ?[]const u8 = null,
    kind: ?[]const u8 = "interactive",
    status: ?[]const u8 = "idle",
    statusUpdatedAt: ?i64 = null,
};

/// 一時ディレクトリの DB と sessions ディレクトリ、偽の prober、設定、モデル表をまとめたもの。
/// Context がポインタを持つので、ヒープに置く。
const Fixture = struct {
    tmp: std.testing.TmpDir,
    arena_state: std.heap.ArenaAllocator,
    db_path: [:0]const u8,
    /// tick に渡す sessions ディレクトリ。テストの中で差し替えてよい。
    sessions_dir: []const u8,
    store: Store,
    prober: FakeProber = .{},
    config: Config = .{},
    table: ModelTable,

    fn init() !*Fixture {
        const self = try std.testing.allocator.create(Fixture);
        errdefer std.testing.allocator.destroy(self);
        self.* = .{
            .tmp = std.testing.tmpDir(.{}),
            .arena_state = std.heap.ArenaAllocator.init(std.testing.allocator),
            .db_path = undefined,
            .sessions_dir = undefined,
            .store = undefined,
            .table = undefined,
        };
        errdefer self.arena_state.deinit();
        errdefer self.tmp.cleanup();
        try self.tmp.dir.createDirPath(io, "sessions");
        self.db_path = try self.path0("cc-ran.db");
        self.sessions_dir = try self.path("sessions");
        self.table = try ModelTable.parse(self.arena(), cc_ran.models_json);
        self.store = try Store.open(self.db_path, .read_write_create, 500);
        errdefer self.store.close();
        try self.store.ensureSchema();
        // tick は、daemon のロックを持っているときだけ書く（spec §5.2）。テストの daemon として取っておく。
        if (!try self.store.tryAcquireDaemonLock(fixture_daemon_pid, null, t0)) return error.TestUnexpectedResult;
        return self;
    }

    fn deinit(self: *Fixture) void {
        self.store.close();
        self.prober.deinit();
        self.tmp.cleanup();
        self.arena_state.deinit();
        std.testing.allocator.destroy(self);
    }

    fn arena(self: *Fixture) std.mem.Allocator {
        return self.arena_state.allocator();
    }

    /// 一時ディレクトリの中のパス（カレントディレクトリからの相対）。
    fn path(self: *Fixture, sub_path: []const u8) ![]const u8 {
        return std.fmt.allocPrint(self.arena(), ".zig-cache/tmp/{s}/{s}", .{ &self.tmp.sub_path, sub_path });
    }

    fn path0(self: *Fixture, sub_path: []const u8) ![:0]const u8 {
        return std.fmt.allocPrintSentinel(self.arena(), ".zig-cache/tmp/{s}/{s}", .{ &self.tmp.sub_path, sub_path }, 0);
    }

    fn tick(self: *Fixture, now: i64) !void {
        return self.tickWith(&self.store, now);
    }

    fn tickWith(self: *Fixture, store: *Store, now: i64) !void {
        var ctx: tick_mod.Context = .{
            .io = io,
            .gpa = std.testing.allocator,
            .store = store,
            .sessions_dir = self.sessions_dir,
            .table = self.table,
            .config = &self.config,
            .prober = self.prober.prober(),
            .daemon_pid = fixture_daemon_pid,
        };
        return tick_mod.tick(&ctx, now);
    }

    fn insert(self: *Fixture, row: EventRow) !void {
        try self.store.insertEvent(row);
    }

    /// sessions/<pid>.json を書く（あれば上書き）。
    fn writeSessionFile(self: *Fixture, spec: SessionFileSpec) !void {
        const json = try std.json.Stringify.valueAlloc(self.arena(), spec, .{ .emit_null_optional_fields = false });
        const name = try std.fmt.allocPrint(self.arena(), "sessions/{d}.json", .{spec.pid});
        try self.tmp.dir.writeFile(io, .{ .sub_path = name, .data = json });
    }

    fn removeSessionFile(self: *Fixture, pid: i64) !void {
        const name = try std.fmt.allocPrint(self.arena(), "sessions/{d}.json", .{pid});
        try self.tmp.dir.deleteFile(io, name);
    }

    /// contracts/fixtures/transcripts/<name>.jsonl を一時ディレクトリにコピーし、そのパスを返す。
    fn copyTranscript(self: *Fixture, name: []const u8) ![]const u8 {
        const sub_path = try std.fmt.allocPrint(self.arena(), "fixtures/transcripts/{s}.jsonl", .{name});
        const bytes = try support.readContract(self.arena(), sub_path);
        const file_name = try std.fmt.allocPrint(self.arena(), "{s}.jsonl", .{name});
        try self.tmp.dir.writeFile(io, .{ .sub_path = file_name, .data = bytes });
        return self.path(file_name);
    }

    fn raw(self: *Fixture) !Raw {
        return Raw.open(self.db_path);
    }

    // --- よく使う読み取り（毎回、生の接続を開いて閉じる） ---

    fn int(self: *Fixture, sql: []const u8) !?i64 {
        var r = try self.raw();
        defer r.close();
        return r.int(sql);
    }

    fn real(self: *Fixture, sql: []const u8) !?f64 {
        var r = try self.raw();
        defer r.close();
        return r.real(sql);
    }

    fn text(self: *Fixture, sql: []const u8) !?[]const u8 {
        var r = try self.raw();
        defer r.close();
        return r.text(self.arena(), sql);
    }

    fn sessionCount(self: *Fixture) !i64 {
        return (try self.int("SELECT COUNT(*) FROM v_sessions")).?;
    }

    /// v_sessions の 1 列（文字列）。行がなければ error.NoRow。
    fn viewText(self: *Fixture, session_id: []const u8, column: []const u8) !?[]const u8 {
        const sql = try std.fmt.allocPrint(self.arena(), "SELECT {s} FROM v_sessions WHERE session_id = '{s}'", .{ column, session_id });
        return self.text(sql);
    }

    fn viewInt(self: *Fixture, session_id: []const u8, column: []const u8) !?i64 {
        const sql = try std.fmt.allocPrint(self.arena(), "SELECT {s} FROM v_sessions WHERE session_id = '{s}'", .{ column, session_id });
        return self.int(sql);
    }

    /// sessions テーブル（内部）の 1 列（整数）。
    fn tableInt(self: *Fixture, session_id: []const u8, column: []const u8) !?i64 {
        const sql = try std.fmt.allocPrint(self.arena(), "SELECT {s} FROM sessions WHERE session_id = '{s}'", .{ column, session_id });
        return self.int(sql);
    }

    fn tableText(self: *Fixture, session_id: []const u8, column: []const u8) !?[]const u8 {
        const sql = try std.fmt.allocPrint(self.arena(), "SELECT {s} FROM sessions WHERE session_id = '{s}'", .{ column, session_id });
        return self.text(sql);
    }

    fn expectAttention(self: *Fixture, session_id: []const u8, expected: []const u8) !void {
        const actual = (try self.viewText(session_id, "attention")).?;
        if (!std.mem.eql(u8, expected, actual)) {
            std.debug.print("session {s}: expected attention {s}, found {s}\n", .{ session_id, expected, actual });
            return error.TestExpectedEqual;
        }
    }
};

/// Store を通さない、生の SQLite 接続。
const Raw = struct {
    db: ?*c.sqlite3,

    fn open(path: [:0]const u8) !Raw {
        var db: ?*c.sqlite3 = null;
        if (c.sqlite3_open_v2(path, &db, c.SQLITE_OPEN_READWRITE, null) != c.SQLITE_OK) {
            _ = c.sqlite3_close_v2(db);
            return error.RawOpenFailed;
        }
        _ = c.sqlite3_busy_timeout(db, 1000);
        return .{ .db = db };
    }

    fn close(self: *Raw) void {
        _ = c.sqlite3_close_v2(self.db);
    }

    /// 結果を返さない SQL を 1 つ実行する。
    fn exec(self: *Raw, sql: [:0]const u8) !void {
        if (c.sqlite3_exec(self.db, sql, null, null, null) != c.SQLITE_OK) {
            std.debug.print("exec failed: {s}\n", .{c.sqlite3_errmsg(self.db)});
            return error.RawExecFailed;
        }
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

    fn real(self: *Raw, sql: []const u8) !?f64 {
        const stmt = try self.prepare(sql);
        defer _ = c.sqlite3_finalize(stmt);
        if (c.sqlite3_step(stmt) != c.SQLITE_ROW) return error.NoRow;
        if (c.sqlite3_column_type(stmt, 0) == c.SQLITE_NULL) return null;
        return c.sqlite3_column_double(stmt, 0);
    }

    /// 1 行目の 1 列目を文字列で返す。NULL なら null。行がなければ error.NoRow。
    fn text(self: *Raw, arena: std.mem.Allocator, sql: []const u8) !?[]const u8 {
        const stmt = try self.prepare(sql);
        defer _ = c.sqlite3_finalize(stmt);
        if (c.sqlite3_step(stmt) != c.SQLITE_ROW) return error.NoRow;
        const value = c.sqlite3_column_text(stmt, 0) orelse return null;
        const len: usize = @intCast(c.sqlite3_column_bytes(stmt, 0));
        return try arena.dupe(u8, value[0..len]);
    }
};

/// Hook のイベント 1 件。ほかの項目は、呼び出し側で struct の値を書き換えて足す。
fn event(received_at: i64, session_id: []const u8, name: []const u8) EventRow {
    return .{ .received_at = received_at, .session_id = session_id, .event = name, .disable_1m = false };
}

fn sessionStart(received_at: i64, session_id: []const u8, source: []const u8) EventRow {
    var row = event(received_at, session_id, "SessionStart");
    row.session_start_source = source;
    return row;
}

// ---------------------------------------------------------------------------
// Hook とセッションファイルの統合
// ---------------------------------------------------------------------------

test "tick: hook then file makes one row" {
    const f = try Fixture.init();
    defer f.deinit();
    var prompt = event(t0, "s1", "UserPromptSubmit");
    prompt.cwd = "/work/demo";
    try f.insert(prompt);
    try f.tick(t0 + 100);

    try f.prober.setAlive(100, null);
    // status は idle だが、更新が attention_since より古いので、Hook の working のまま。
    try f.writeSessionFile(.{ .pid = 100, .sessionId = "s1", .name = "名前付き", .cwd = "/file/cwd", .kind = "interactive", .status = "idle", .statusUpdatedAt = t0 - 5_000 });
    try f.tick(t0 + 200);

    try std.testing.expectEqual(@as(i64, 1), try f.sessionCount());
    try f.expectAttention("s1", "working");
    try std.testing.expectEqualStrings("interactive", (try f.viewText("s1", "kind")).?);
    try std.testing.expectEqualStrings("名前付き", (try f.viewText("s1", "display_name")).?);
    try std.testing.expectEqualStrings("/work/demo", (try f.viewText("s1", "cwd")).?);
    try std.testing.expectEqual(@as(?i64, 100), try f.tableInt("s1", "pid"));
}

test "tick: file then hook makes one row" {
    const f = try Fixture.init();
    defer f.deinit();
    try f.prober.setAlive(100, null);
    try f.writeSessionFile(.{ .pid = 100, .sessionId = "s1", .name = "demo", .kind = "bg", .status = "busy", .statusUpdatedAt = t0 });
    try f.tick(t0 + 100);
    try f.expectAttention("s1", "working");

    try f.insert(event(t0 + 200, "s1", "PermissionRequest"));
    try f.tick(t0 + 300);

    try std.testing.expectEqual(@as(i64, 1), try f.sessionCount());
    try f.expectAttention("s1", "needs_permission");
    try std.testing.expectEqualStrings("bg", (try f.viewText("s1", "kind")).?);
    try std.testing.expectEqualStrings("demo", (try f.viewText("s1", "display_name")).?);
}

test "tick: a file-only session takes attention from status" {
    const f = try Fixture.init();
    defer f.deinit();
    for ([_]i64{ 101, 102, 103 }) |pid| try f.prober.setAlive(pid, null);
    try f.writeSessionFile(.{ .pid = 101, .sessionId = "busy-s", .status = "busy", .statusUpdatedAt = t0 });
    try f.writeSessionFile(.{ .pid = 102, .sessionId = "idle-s", .status = "idle", .statusUpdatedAt = t0 });
    try f.writeSessionFile(.{ .pid = 103, .sessionId = "odd-s", .status = "thinking", .statusUpdatedAt = t0 });
    try f.tick(t0 + 100);

    try f.expectAttention("busy-s", "working");
    try f.expectAttention("idle-s", "idle");
    try f.expectAttention("odd-s", "idle");
    try std.testing.expectEqual(@as(?i64, t0), try f.viewInt("busy-s", "attention_since"));

    // ファイルの status が変われば、Hook のイベントがない間は追いかける。
    try f.writeSessionFile(.{ .pid = 101, .sessionId = "busy-s", .status = "idle", .statusUpdatedAt = t0 + 500 });
    try f.tick(t0 + 600);
    try f.expectAttention("busy-s", "idle");
    try std.testing.expectEqual(@as(?i64, t0 + 500), try f.viewInt("busy-s", "attention_since"));
}

test "tick: resume with a new pid updates pid and does not end the session" {
    const f = try Fixture.init();
    defer f.deinit();
    try f.prober.setAlive(100, "start-A");
    try f.writeSessionFile(.{ .pid = 100, .sessionId = "s1", .procStart = "start-A" });
    try f.insert(sessionStart(t0, "s1", "startup"));
    try f.tick(t0 + 100);
    try f.expectAttention("s1", "idle");

    // 古いプロセスは終わり、同じ session_id が新しい pid で戻ってくる。
    f.prober.kill(100);
    try f.removeSessionFile(100);
    try f.prober.setAlive(200, "start-B");
    try f.writeSessionFile(.{ .pid = 200, .sessionId = "s1", .procStart = "start-B" });
    try f.tick(t0 + 200);

    try f.expectAttention("s1", "idle");
    try std.testing.expectEqual(@as(?i64, 200), try f.tableInt("s1", "pid"));
    try std.testing.expectEqualStrings("start-B", (try f.tableText("s1", "proc_start")).?);
}

test "tick: SessionStart resume after SessionEnd returns to idle" {
    const f = try Fixture.init();
    defer f.deinit();
    try f.insert(sessionStart(t0, "s1", "startup"));
    try f.insert(event(t0 + 100, "s1", "SessionEnd"));
    try f.tick(t0 + 200);
    try f.expectAttention("s1", "ended");
    try std.testing.expectEqual(@as(?i64, t0 + 100), try f.tableInt("s1", "ended_at"));

    try f.insert(sessionStart(t0 + 300, "s1", "resume"));
    try f.tick(t0 + 400);
    try f.expectAttention("s1", "idle");
    try std.testing.expectEqual(@as(?i64, null), try f.tableInt("s1", "ended_at"));

    // ended でなくなったので、猶予時間が過ぎても消えない。
    try f.tick(t0 + 400 + grace_ms);
    try std.testing.expectEqual(@as(i64, 1), try f.sessionCount());
}

test "tick: clear ends the old session and starts the new one with the same pid" {
    const f = try Fixture.init();
    defer f.deinit();
    try f.prober.setAlive(100, null);
    try f.writeSessionFile(.{ .pid = 100, .sessionId = "old" });
    try f.insert(sessionStart(t0, "old", "startup"));
    try f.tick(t0 + 50);

    // /clear：同じプロセスのまま、古い session_id が終わり、新しい session_id が始まる。
    try f.insert(event(t0 + 100, "old", "SessionEnd"));
    try f.insert(sessionStart(t0 + 110, "new", "clear"));
    try f.writeSessionFile(.{ .pid = 100, .sessionId = "new" });
    try f.tick(t0 + 200);

    try std.testing.expectEqual(@as(i64, 2), try f.sessionCount());
    try f.expectAttention("old", "ended");
    try f.expectAttention("new", "idle");
    try std.testing.expectEqual(@as(?i64, 100), try f.tableInt("new", "pid"));
}

test "tick: a resume hook that arrives before the new session file does not end the session" {
    const f = try Fixture.init();
    defer f.deinit();
    try f.prober.setAlive(100, "start-A");
    try f.writeSessionFile(.{ .pid = 100, .sessionId = "s1", .procStart = "start-A" });
    try f.insert(sessionStart(t0, "s1", "startup"));
    try f.tick(t0 + 100);

    // /exit：プロセス 100 が終わり、ファイルも消える。
    try f.insert(event(t0 + 200, "s1", "SessionEnd"));
    f.prober.kill(100);
    try f.removeSessionFile(100);
    try f.tick(t0 + 300);
    try f.expectAttention("s1", "ended");

    // `claude --resume s1`：新しいプロセス 200 の Hook が、200.json より先に届く。
    try f.prober.setAlive(200, "start-B");
    try f.insert(sessionStart(t0 + 400, "s1", "resume"));
    try f.tick(t0 + 500);
    try f.expectAttention("s1", "idle");

    // ファイルが現れた後の承認待ちも取りこぼさない。
    try f.writeSessionFile(.{ .pid = 200, .sessionId = "s1", .procStart = "start-B" });
    try f.insert(event(t0 + 600, "s1", "PermissionRequest"));
    try f.tick(t0 + 700);
    try f.expectAttention("s1", "needs_permission");
    try std.testing.expectEqual(@as(?i64, 200), try f.tableInt("s1", "pid"));
}

test "tick: SessionStart compact keeps the pid" {
    const f = try Fixture.init();
    defer f.deinit();
    try f.prober.setAlive(100, null);
    try f.writeSessionFile(.{ .pid = 100, .sessionId = "s1" });
    try f.insert(sessionStart(t0, "s1", "startup"));
    try f.tick(t0 + 100);

    // compact は同じプロセスの続き。ファイルが見えない tick でも、記録した pid で生存確認を続ける。
    f.sessions_dir = try f.path("no-such-dir");
    try f.insert(sessionStart(t0 + 200, "s1", "compact"));
    f.prober.kill(100);
    try f.tick(t0 + 300);
    try f.expectAttention("s1", "ended");
}

test "tick: when one session has a stale file and a live file, the live one wins" {
    const f = try Fixture.init();
    defer f.deinit();
    // クラッシュで残った古いファイルと、再開した新しいプロセスのファイル。
    // ディレクトリを読む順序に左右されないよう、名前の順と書く順の両方を変えた 2 組を使う。
    try f.prober.setAlive(1234, null);
    try f.writeSessionFile(.{ .pid = 1234, .sessionId = "s1", .statusUpdatedAt = t0 });
    try f.writeSessionFile(.{ .pid = 30000, .sessionId = "s1", .statusUpdatedAt = t0 + 50 });
    try f.writeSessionFile(.{ .pid = 1000, .sessionId = "s2", .statusUpdatedAt = t0 + 50 });
    try f.prober.setAlive(2000, null);
    try f.writeSessionFile(.{ .pid = 2000, .sessionId = "s2", .statusUpdatedAt = t0 });
    try f.tick(t0 + 100);

    try f.expectAttention("s1", "idle");
    try std.testing.expectEqual(@as(?i64, 1234), try f.tableInt("s1", "pid"));
    try f.expectAttention("s2", "idle");
    try std.testing.expectEqual(@as(?i64, 2000), try f.tableInt("s2", "pid"));
}

test "tick: when one session has two live files, the newer statusUpdatedAt wins" {
    const f = try Fixture.init();
    defer f.deinit();
    try f.prober.setAlive(3001, null);
    try f.prober.setAlive(3002, null);
    try f.prober.setAlive(3003, null);
    try f.writeSessionFile(.{ .pid = 3001, .sessionId = "s1", .statusUpdatedAt = t0 });
    try f.writeSessionFile(.{ .pid = 3002, .sessionId = "s1", .statusUpdatedAt = t0 + 50 });
    try f.writeSessionFile(.{ .pid = 3003, .sessionId = "s1", .statusUpdatedAt = t0 + 10 });
    // statusUpdatedAt のないファイルは最も古いとみなす（名前の順と書く順を変えた 2 組）。
    for ([_]i64{ 3010, 3011, 3020, 3021 }) |pid| try f.prober.setAlive(pid, null);
    try f.writeSessionFile(.{ .pid = 3010, .sessionId = "s2" });
    try f.writeSessionFile(.{ .pid = 3011, .sessionId = "s2", .statusUpdatedAt = t0 });
    try f.writeSessionFile(.{ .pid = 3021, .sessionId = "s3" });
    try f.writeSessionFile(.{ .pid = 3020, .sessionId = "s3", .statusUpdatedAt = t0 });
    try f.tick(t0 + 100);

    try std.testing.expectEqual(@as(?i64, 3002), try f.tableInt("s1", "pid"));
    try std.testing.expectEqual(@as(?i64, 3011), try f.tableInt("s2", "pid"));
    try std.testing.expectEqual(@as(?i64, 3020), try f.tableInt("s3", "pid"));
}

test "tick: without hooks, a file that names a new session ends the old row of that pid" {
    const f = try Fixture.init();
    defer f.deinit();
    try f.prober.setAlive(100, "start-A");
    try f.writeSessionFile(.{ .pid = 100, .sessionId = "old", .procStart = "start-A" });
    try f.tick(t0);
    try f.expectAttention("old", "idle");

    // /clear：同じプロセスのファイルが、新しい session_id に書き換わる。
    try f.writeSessionFile(.{ .pid = 100, .sessionId = "new", .procStart = "start-A" });
    try f.tick(t0 + 1_000);

    try std.testing.expectEqual(@as(i64, 2), try f.sessionCount());
    try f.expectAttention("old", "ended");
    try std.testing.expectEqual(@as(?i64, t0 + 1_000), try f.tableInt("old", "ended_at"));
    try f.expectAttention("new", "idle");
}

test "tick: a dropped SessionEnd does not leave a ghost row after /clear" {
    const f = try Fixture.init();
    defer f.deinit();
    try f.prober.setAlive(100, null);
    try f.writeSessionFile(.{ .pid = 100, .sessionId = "old" });
    try f.insert(sessionStart(t0, "old", "startup"));
    try f.insert(event(t0 + 10, "old", "UserPromptSubmit"));
    try f.tick(t0 + 50);
    try f.expectAttention("old", "working");

    // old の SessionEnd が届かなかった（Hook が DB を待ちきれずに捨てた）。
    try f.insert(sessionStart(t0 + 110, "new", "clear"));
    try f.writeSessionFile(.{ .pid = 100, .sessionId = "new" });
    try f.tick(t0 + 200);

    try f.expectAttention("old", "ended");
    try f.expectAttention("new", "idle");
}

test "tick: a row of the same pid but another process start is left to the liveness check" {
    const f = try Fixture.init();
    defer f.deinit();
    // procStart が違えば別のプロセス。持ち主の規則では終わらせず、生存確認に任せる。
    try f.prober.setAlive(100, null);
    try f.writeSessionFile(.{ .pid = 100, .sessionId = "a", .procStart = "start-A" });
    try f.tick(t0);
    try f.writeSessionFile(.{ .pid = 100, .sessionId = "b", .procStart = "start-B" });
    try f.tick(t0 + 1_000);

    try f.expectAttention("a", "idle");
    try f.expectAttention("b", "idle");
}

// ---------------------------------------------------------------------------
// 生存確認
// ---------------------------------------------------------------------------

test "tick: a dead pid ends the session" {
    const f = try Fixture.init();
    defer f.deinit();
    try f.prober.setAlive(100, null);
    try f.writeSessionFile(.{ .pid = 100, .sessionId = "s1" });
    try f.tick(t0);
    try f.expectAttention("s1", "idle");

    // ファイルは残ったまま、プロセスだけが消える（クラッシュ）。
    f.prober.kill(100);
    try f.tick(t0 + 5_000);
    try f.expectAttention("s1", "ended");
    try std.testing.expectEqual(@as(?i64, t0 + 5_000), try f.viewInt("s1", "attention_since"));
    try std.testing.expectEqual(@as(?i64, t0 + 5_000), try f.tableInt("s1", "ended_at"));
}

test "tick: a procStart mismatch ends the session" {
    const f = try Fixture.init();
    defer f.deinit();
    try f.prober.setAlive(100, "start-A");
    try f.writeSessionFile(.{ .pid = 100, .sessionId = "s1", .procStart = "start-A" });
    try f.tick(t0);
    try f.expectAttention("s1", "idle");

    // pid が別のプロセスに再利用された。
    try f.prober.setAlive(100, "start-B");
    try f.tick(t0 + 1_000);
    try f.expectAttention("s1", "ended");
}

test "tick: a null procStart is not a mismatch" {
    const f = try Fixture.init();
    defer f.deinit();
    // 記録が null で OS の値がある場合と、記録があって OS の値が null の場合。
    try f.prober.setAlive(100, "start-B");
    try f.writeSessionFile(.{ .pid = 100, .sessionId = "no-record" });
    try f.prober.setAlive(101, null);
    try f.writeSessionFile(.{ .pid = 101, .sessionId = "no-os-value", .procStart = "start-A" });
    try f.tick(t0);
    try f.tick(t0 + 1_000);

    try f.expectAttention("no-record", "idle");
    try f.expectAttention("no-os-value", "idle");
}

test "tick: a file of a dead process does not create or resurrect a row" {
    const f = try Fixture.init();
    defer f.deinit();
    try f.writeSessionFile(.{ .pid = 100, .sessionId = "ghost" });
    try f.tick(t0);
    try std.testing.expectEqual(@as(i64, 0), try f.sessionCount());

    try f.prober.setAlive(101, null);
    try f.writeSessionFile(.{ .pid = 101, .sessionId = "s2" });
    try f.tick(t0);
    f.prober.kill(101);
    try f.tick(t0 + 1_000);
    try f.expectAttention("s2", "ended");
    try f.tick(t0 + 1_000 + grace_ms);
    try std.testing.expectEqual(@as(i64, 0), try f.sessionCount());

    // ファイルが残っていても、消した行は戻らない。
    try f.tick(t0 + 1_000 + grace_ms + 2_000);
    try std.testing.expectEqual(@as(i64, 0), try f.sessionCount());
}

// ---------------------------------------------------------------------------
// 削除
// ---------------------------------------------------------------------------

test "tick: an ended row is deleted after the grace period" {
    const f = try Fixture.init();
    defer f.deinit();
    try f.insert(sessionStart(t0, "s1", "startup"));
    try f.insert(event(t0 + 1_000, "s1", "SessionEnd"));
    try f.tick(t0 + 1_000);
    try f.expectAttention("s1", "ended");
    // ended の後に届いたイベントは、ended_at（猶予の起点）を動かさない。
    try f.insert(event(t0 + 2_000, "s1", "Stop"));
    try f.tick(t0 + 2_000);

    try f.tick(t0 + 1_000 + grace_ms - 1);
    try std.testing.expectEqual(@as(i64, 1), try f.sessionCount());
    try f.tick(t0 + 1_000 + grace_ms);
    try std.testing.expectEqual(@as(i64, 0), try f.sessionCount());
}

test "tick: the grace period comes from config.ended_grace_ms" {
    const f = try Fixture.init();
    defer f.deinit();
    f.config.ended_grace_ms = 10_000;
    try f.insert(sessionStart(t0, "s1", "startup"));
    try f.insert(event(t0 + 1_000, "s1", "SessionEnd"));
    try f.tick(t0 + 1_000);

    try f.tick(t0 + 1_000 + 9_999);
    try std.testing.expectEqual(@as(i64, 1), try f.sessionCount());
    try f.tick(t0 + 1_000 + 10_000);
    try std.testing.expectEqual(@as(i64, 0), try f.sessionCount());
}

test "tick: a hook-only session expires 24 hours after its last activity" {
    const f = try Fixture.init();
    defer f.deinit();
    // 最後の活動は、後のイベントの t0 + 1_000。
    try f.insert(event(t0, "hook-only", "UserPromptSubmit"));
    try f.insert(event(t0 + 1_000, "hook-only", "Stop"));
    try f.prober.setAlive(100, null);
    try f.writeSessionFile(.{ .pid = 100, .sessionId = "with-pid", .statusUpdatedAt = t0 });
    try f.tick(t0 + 1_000);
    try std.testing.expectEqual(@as(i64, 2), try f.sessionCount());

    try f.tick(t0 + 1_000 + tick_mod.hook_only_ttl_ms - 1);
    try std.testing.expectEqual(@as(i64, 2), try f.sessionCount());

    // pid の分かっている行は、生きている限り時間では消えない。
    try f.tick(t0 + 1_000 + tick_mod.hook_only_ttl_ms);
    try std.testing.expectEqual(@as(i64, 1), try f.sessionCount());
    try f.expectAttention("with-pid", "idle");
}

// ---------------------------------------------------------------------------
// reconcile とコンテキスト
// ---------------------------------------------------------------------------

test "tick: an interrupted turn reconciles to idle after 3 seconds" {
    const f = try Fixture.init();
    defer f.deinit();
    try f.prober.setAlive(100, null);
    try f.writeSessionFile(.{ .pid = 100, .sessionId = "s1", .status = "busy", .statusUpdatedAt = t0 });
    try f.insert(event(t0 + 100, "s1", "UserPromptSubmit"));
    try f.tick(t0 + 200);
    try f.expectAttention("s1", "working");

    // Esc で中断：Stop は来ず、ファイルの status だけが idle になる。
    try f.writeSessionFile(.{ .pid = 100, .sessionId = "s1", .status = "idle", .statusUpdatedAt = t0 + 1_000 });
    try f.tick(t0 + 3_999);
    try f.expectAttention("s1", "working");
    try f.tick(t0 + 4_000);
    try f.expectAttention("s1", "idle");
    try std.testing.expectEqual(@as(?i64, t0 + 1_000), try f.viewInt("s1", "attention_since"));
}

test "tick: a daemon that has lost its lock writes nothing" {
    // 止まっていた daemon が起き、別の daemon がロックを引き継いだ後で tick した場合（spec §5.2）。
    const f = try Fixture.init();
    defer f.deinit();
    try f.insert(sessionStart(t0, "s1", "startup"));
    {
        var r = try f.raw();
        defer r.close();
        try r.exec("UPDATE monitor_state SET daemon_pid = 4000002, daemon_heartbeat_at = 1800000000500 WHERE id = 1");
    }
    try std.testing.expectError(error.DaemonLockLost, f.tick(t0 + 1_000));
    try std.testing.expectEqual(@as(i64, 0), try f.sessionCount());
    try std.testing.expectEqual(@as(?i64, 0), try f.int("SELECT last_processed_seq FROM monitor_state"));
    try std.testing.expectEqual(@as(?i64, 4_000_002), try f.int("SELECT daemon_pid FROM monitor_state"));
}

test "tick: a daemon that still holds its lock writes as usual" {
    const f = try Fixture.init();
    defer f.deinit();
    try f.insert(sessionStart(t0, "s1", "startup"));
    try f.tick(t0 + 1_000);
    try std.testing.expectEqual(@as(i64, 1), try f.sessionCount());
}

fn by(agent: []const u8, row: EventRow) EventRow {
    var copy = row;
    copy.agent_id = agent;
    return copy;
}

test "tick: a permission dialog closed with Esc reconciles to idle after 3 seconds" {
    const f = try Fixture.init();
    defer f.deinit();
    try f.prober.setAlive(100, null);
    try f.writeSessionFile(.{ .pid = 100, .sessionId = "s1", .status = "busy", .statusUpdatedAt = t0 });
    try f.insert(event(t0 + 100, "s1", "UserPromptSubmit"));
    try f.insert(event(t0 + 200, "s1", "PermissionRequest"));
    try f.writeSessionFile(.{ .pid = 100, .sessionId = "s1", .status = "waiting", .statusUpdatedAt = t0 + 210 });
    try f.tick(t0 + 300);
    try f.expectAttention("s1", "needs_permission");

    // ダイアログを出したままなら、何秒たっても needs_permission のまま。
    try f.tick(t0 + 60_000);
    try f.expectAttention("s1", "needs_permission");

    // 拒否や Esc：Hook は来ず、ファイルの status だけが idle になる。
    try f.writeSessionFile(.{ .pid = 100, .sessionId = "s1", .status = "idle", .statusUpdatedAt = t0 + 61_000 });
    try f.tick(t0 + 63_999);
    try f.expectAttention("s1", "needs_permission");
    try f.tick(t0 + 64_000);
    try f.expectAttention("s1", "idle");
    try std.testing.expectEqual(@as(?i64, t0 + 61_000), try f.viewInt("s1", "attention_since"));
}

test "tick: parallel subagent dialogs stay needs_permission until the last one is answered" {
    // E2E（2026-12-29、手順 10）で記録したイベントの順。ファイルは最初のダイアログから最後の回答まで waiting のまま。
    const f = try Fixture.init();
    defer f.deinit();
    try f.prober.setAlive(100, null);
    try f.writeSessionFile(.{ .pid = 100, .sessionId = "s1", .status = "busy", .statusUpdatedAt = t0 });
    try f.insert(event(t0, "s1", "UserPromptSubmit"));
    try f.insert(by("a1", event(t0 + 7_000, "s1", "PermissionRequest")));
    try f.writeSessionFile(.{ .pid = 100, .sessionId = "s1", .status = "waiting", .statusUpdatedAt = t0 + 7_000 });
    try f.insert(event(t0 + 8_400, "s1", "Stop")); // 親はサブエージェントを起動した直後にターンを終える
    try f.insert(by("a2", event(t0 + 8_500, "s1", "PermissionRequest")));
    try f.tick(t0 + 9_000);
    try f.expectAttention("s1", "needs_permission");

    // a1 に答える → a1 が終わる → 自動のターン（UserPromptSubmit → Stop）。a2 のダイアログは残っている。
    try f.insert(by("a1", event(t0 + 13_600, "s1", "PostToolUse")));
    try f.insert(by("a1", event(t0 + 15_000, "s1", "SubagentStop")));
    try f.tick(t0 + 15_100);
    try f.expectAttention("s1", "needs_permission");
    try f.insert(event(t0 + 15_100, "s1", "UserPromptSubmit"));
    try f.tick(t0 + 15_200);
    try f.expectAttention("s1", "needs_permission");
    try f.insert(event(t0 + 16_300, "s1", "Stop"));
    try f.tick(t0 + 17_000);
    try f.expectAttention("s1", "needs_permission");
    try std.testing.expectEqual(@as(?i64, t0 + 7_000), try f.viewInt("s1", "attention_since"));

    // a2 に答えると、ファイルは busy になる。a2 が終わった後の自動のターンで working に戻る
    // （戻した needs_permission はエージェントを持たないので、a2 の PostToolUse では解除されない。spec §3.2）。
    try f.writeSessionFile(.{ .pid = 100, .sessionId = "s1", .status = "busy", .statusUpdatedAt = t0 + 18_300 });
    try f.insert(by("a2", event(t0 + 18_300, "s1", "PostToolUse")));
    try f.insert(by("a2", event(t0 + 20_000, "s1", "SubagentStop")));
    try f.insert(event(t0 + 20_100, "s1", "UserPromptSubmit"));
    try f.tick(t0 + 20_200);
    try f.expectAttention("s1", "working");
}

test "tick: context comes from the transcript" {
    const f = try Fixture.init();
    defer f.deinit();
    var start = sessionStart(t0, "s1", "startup");
    start.transcript_path = try f.copyTranscript("last-assistant");
    start.model = "claude-haiku-4-5"; // transcript のモデルが優先される
    try f.insert(start);
    try f.tick(t0 + 100);

    try std.testing.expectEqual(@as(?i64, 123_456), try f.viewInt("s1", "context_used_tokens"));
    try std.testing.expectEqual(@as(?i64, 1_000_000), try f.viewInt("s1", "context_window_tokens"));
    try std.testing.expectEqualStrings("claude-opus-5-5", (try f.viewText("s1", "model")).?);
    try std.testing.expectEqualStrings("builtin", (try f.viewText("s1", "window_source")).?);
    try std.testing.expectEqualStrings("ok", (try f.viewText("s1", "context_level")).?);
    const ratio = (try f.real("SELECT context_ratio FROM v_sessions WHERE session_id = 's1'")).?;
    try std.testing.expectApproxEqAbs(@as(f64, 0.123456), ratio, 1e-9);
}

test "tick: a missing transcript leaves the context unknown" {
    const f = try Fixture.init();
    defer f.deinit();
    var start = sessionStart(t0, "s1", "startup");
    start.transcript_path = try f.path("no-such-transcript.jsonl");
    try f.insert(start);
    try f.tick(t0 + 100);

    try std.testing.expectEqual(@as(?i64, null), try f.viewInt("s1", "context_used_tokens"));
    try std.testing.expectEqual(@as(?i64, null), try f.viewInt("s1", "context_window_tokens"));
    try std.testing.expectEqualStrings("unknown", (try f.viewText("s1", "context_level")).?);
    try std.testing.expectEqualStrings("unknown", (try f.viewText("s1", "window_source")).?);
    try std.testing.expectEqual(@as(?f64, null), try f.real("SELECT context_ratio FROM v_sessions WHERE session_id = 's1'"));
}

test "tick: an unreadable transcript does not stop the tick" {
    const f = try Fixture.init();
    defer f.deinit();
    // ディレクトリは transcript として読めない（FileNotFound 以外のエラーになる）。
    var start = sessionStart(t0, "s1", "startup");
    start.transcript_path = f.sessions_dir;
    try f.insert(start);
    try f.tick(t0 + 100);

    try f.expectAttention("s1", "idle");
    try std.testing.expectEqual(@as(?i64, null), try f.viewInt("s1", "context_used_tokens"));
}

test "tick: disable_1m is sticky" {
    const f = try Fixture.init();
    defer f.deinit();
    var start = sessionStart(t0, "s1", "startup");
    start.transcript_path = try f.copyTranscript("last-assistant");
    start.disable_1m = true;
    try f.insert(start);
    try f.tick(t0 + 100);
    try std.testing.expectEqual(@as(?i64, 200_000), try f.viewInt("s1", "context_window_tokens"));

    // 後のイベントの disable_1m = false では消えない。
    try f.insert(event(t0 + 200, "s1", "UserPromptSubmit"));
    try f.tick(t0 + 300);
    try std.testing.expectEqual(@as(?i64, 200_000), try f.viewInt("s1", "context_window_tokens"));
    try std.testing.expectEqual(@as(?i64, 1), try f.tableInt("s1", "disable_1m"));
}

test "tick: display_name falls back to the last directory of cwd, then the session id" {
    const f = try Fixture.init();
    defer f.deinit();
    var with_cwd = event(t0, "abcdefgh-1111", "UserPromptSubmit");
    with_cwd.cwd = "C:\\Users\\デモ\\プロジェクト";
    try f.insert(with_cwd);
    try f.insert(event(t0, "zyxwvuts-2222", "UserPromptSubmit"));
    try f.tick(t0 + 100);

    try std.testing.expectEqualStrings("プロジェクト", (try f.viewText("abcdefgh-1111", "display_name")).?);
    try std.testing.expectEqualStrings("zyxwvuts", (try f.viewText("zyxwvuts-2222", "display_name")).?);
}

test "tick: sort_rank follows attention" {
    const f = try Fixture.init();
    defer f.deinit();
    try f.insert(event(t0, "s-work", "UserPromptSubmit"));
    try f.insert(event(t0, "s-done", "UserPromptSubmit"));
    try f.insert(event(t0 + 10, "s-done", "Stop"));
    try f.insert(event(t0 + 20, "s-perm", "PermissionRequest"));
    try f.tick(t0 + 100);

    try std.testing.expectEqual(@as(?i64, 0), try f.viewInt("s-perm", "sort_rank"));
    try std.testing.expectEqual(@as(?i64, 1), try f.viewInt("s-done", "sort_rank"));
    try std.testing.expectEqual(@as(?i64, 2), try f.viewInt("s-work", "sort_rank"));
}

// ---------------------------------------------------------------------------
// 進み具合、monitor_state、イベントの削除
// ---------------------------------------------------------------------------

test "tick: progress is durable across ticks and a reopened store" {
    const f = try Fixture.init();
    defer f.deinit();
    try f.prober.setAlive(100, null);
    try f.writeSessionFile(.{ .pid = 100, .sessionId = "s1" });
    try f.insert(sessionStart(t0, "s1", "startup"));
    try f.tick(t0 + 100);
    f.prober.kill(100);
    try f.tick(t0 + 200);
    try std.testing.expectEqual(@as(?i64, t0 + 200), try f.viewInt("s1", "attention_since"));

    // 同じイベントをもう一度適用すると、SessionStart で idle に戻ってから、新しい時刻で ended になってしまう。
    try f.tick(t0 + 300);
    try std.testing.expectEqual(@as(?i64, t0 + 200), try f.viewInt("s1", "attention_since"));

    var reopened = try Store.open(f.db_path, .read_write_create, 500);
    defer reopened.close();
    try f.tickWith(&reopened, t0 + 400);
    try std.testing.expectEqual(@as(?i64, t0 + 200), try f.viewInt("s1", "attention_since"));
    try f.expectAttention("s1", "ended");
}

test "tick: all pending events are applied in one tick" {
    const f = try Fixture.init();
    defer f.deinit();
    // 一度に読む件数を小さく区切る実装でも、溜まった分を最後まで処理する。
    const count = 1_100;
    for (0..count) |i| try f.insert(event(t0 + @as(i64, @intCast(i)), "s1", "PreToolUse"));
    try f.insert(event(t0 + count, "s1", "Stop"));
    try f.tick(t0 + count + 100);

    try f.expectAttention("s1", "done");
    try std.testing.expectEqual(try f.int("SELECT MAX(seq) FROM events"), try f.int("SELECT last_processed_seq FROM monitor_state"));
}

test "tick: hooks_seen and last_hook_at are set" {
    const f = try Fixture.init();
    defer f.deinit();
    try f.insert(event(t0 + 10, "s1", "UserPromptSubmit"));
    try f.insert(event(t0 + 20, "s1", "Stop"));
    try f.tick(t0 + 100);

    try std.testing.expectEqual(@as(?i64, t0 + 20), try f.int("SELECT last_hook_at FROM monitor_state"));
    try std.testing.expectEqual(@as(?i64, 1), try f.int("SELECT hooks_seen FROM monitor_state"));
    try std.testing.expectEqual(try f.int("SELECT MAX(seq) FROM events"), try f.int("SELECT last_processed_seq FROM monitor_state"));

    // 新しいイベントのない tick では、last_hook_at を変えない。
    try f.tick(t0 + 200);
    try std.testing.expectEqual(@as(?i64, t0 + 20), try f.int("SELECT last_hook_at FROM monitor_state"));
}

test "tick: old processed events are pruned" {
    const f = try Fixture.init();
    defer f.deinit();
    const now = t0 + 2 * tick_mod.event_retention_ms;
    try f.insert(event(now - tick_mod.event_retention_ms - 1, "s1", "UserPromptSubmit"));
    try f.insert(event(now - tick_mod.event_retention_ms, "s1", "PreToolUse"));
    try f.insert(event(now - 1_000, "s1", "Stop"));
    try f.tick(now);

    try std.testing.expectEqual(@as(?i64, 2), try f.int("SELECT COUNT(*) FROM events"));
    try std.testing.expectEqual(@as(?i64, now - tick_mod.event_retention_ms), try f.int("SELECT MIN(received_at) FROM events"));
    try f.expectAttention("s1", "done");
}

// ---------------------------------------------------------------------------
// 壊れた入力とエラー
// ---------------------------------------------------------------------------

test "tick: a broken session file does not stop the tick" {
    const f = try Fixture.init();
    defer f.deinit();
    const broken = try support.readContract(f.arena(), "fixtures/session-files/broken.json");
    try f.tmp.dir.writeFile(io, .{ .sub_path = "sessions/999.json", .data = broken });
    try f.prober.setAlive(100, null);
    try f.writeSessionFile(.{ .pid = 100, .sessionId = "s1" });
    try f.tick(t0);

    try std.testing.expectEqual(@as(i64, 1), try f.sessionCount());
    try f.expectAttention("s1", "idle");
}

test "tick: a missing sessions_dir is fine" {
    const f = try Fixture.init();
    defer f.deinit();
    f.sessions_dir = try f.path("no-such-dir");
    try f.insert(event(t0, "s1", "UserPromptSubmit"));
    try f.tick(t0 + 100);

    try f.expectAttention("s1", "working");
}

test "tick: an unreadable sessions_dir counts as no files and events are still applied" {
    const f = try Fixture.init();
    defer f.deinit();
    // sessions_dir がディレクトリでない（読めない）。spec §13：セッションファイルが壊れても Hook だけで動く。
    try f.tmp.dir.writeFile(io, .{ .sub_path = "not-a-dir", .data = "x" });
    f.sessions_dir = try f.path("not-a-dir");
    try f.insert(event(t0, "s1", "UserPromptSubmit"));
    try f.tick(t0 + 100);
    try f.expectAttention("s1", "working");

    try f.insert(event(t0 + 200, "s1", "PermissionRequest"));
    try f.tick(t0 + 300);
    try f.expectAttention("s1", "needs_permission");
    try std.testing.expectEqual(@as(?i64, 2), try f.int("SELECT last_processed_seq FROM monitor_state"));
}

test "tick: a failing tick writes nothing" {
    const f = try Fixture.init();
    defer f.deinit();
    try f.insert(event(t0, "s1", "UserPromptSubmit"));
    try f.tick(t0 + 100);
    const processed = try f.int("SELECT last_processed_seq FROM monitor_state");

    // s2 の行を書こうとすると失敗するようにして、s1 を書いた後の段階で失敗させる。
    {
        var r = try f.raw();
        defer r.close();
        try r.exec("CREATE TRIGGER fail_s2 BEFORE INSERT ON sessions WHEN NEW.session_id = 's2' BEGIN SELECT RAISE(ABORT, 'test'); END");
    }
    try f.insert(event(t0 + 200, "s1", "Stop"));
    try f.insert(event(t0 + 210, "s2", "Stop"));
    if (f.tick(t0 + 300)) |_| return error.TestExpectedError else |_| {}

    try std.testing.expectEqual(processed, try f.int("SELECT last_processed_seq FROM monitor_state"));
    try std.testing.expectEqual(@as(i64, 1), try f.sessionCount());
    try f.expectAttention("s1", "working");
}

test {
    std.testing.refAllDecls(tick_mod);
}
