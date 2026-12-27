//! CLI のテスト（cli_hook_test.zig、cli_daemon_test.zig、cli_status_test.zig）の共通処理。
//! ビルドした本物の cc-ran（test_options.cc_ran_exe）を子プロセスとして実行する。
//! 環境変数は、CC_RAN_HOME と CLAUDE_CONFIG_DIR を一時ディレクトリに向け、
//! CC_RAN_DAEMON_MAX_RUNTIME_MS で daemon が自分で終わるようにする。

const std = @import("std");
const test_options = @import("test_options");
const cc_ran = @import("cc_ran");
const support = @import("support.zig");

const c = cc_ran.sqlite_c;
const Store = cc_ran.store.Store;

pub const io = std.testing.io;

pub fn nowMs() i64 {
    return std.Io.Clock.real.now(io).toMilliseconds();
}

pub fn sleepMs(ms: i64) void {
    io.sleep(.fromMilliseconds(ms), .awake) catch {};
}

pub const Options = struct {
    /// CC_RAN_HOME にする、一時ディレクトリの中のパス。
    home_sub: []const u8 = "home",
    /// true なら、DB を先に作り、heartbeat を 1 時間先にして、hook が daemon を起動しないようにする。
    suppress_daemon: bool = true,
    /// CC_RAN_DAEMON_MAX_RUNTIME_MS
    daemon_max_runtime_ms: i64 = 3_000,
};

pub const RunResult = struct {
    exit_code: ?u8,
    stdout: []const u8,
    stderr: []const u8,
    elapsed_ms: i64,
};

/// 一時ディレクトリ、子プロセスの環境変数、DB の場所をまとめたもの。
pub const Fixture = struct {
    tmp: std.testing.TmpDir,
    arena_state: std.heap.ArenaAllocator,
    env: std.process.Environ.Map,
    /// CC_RAN_HOME（カレントディレクトリからの相対ではなく、絶対パス）
    home: []const u8,
    db_path: [:0]const u8,
    /// ビルドした cc-ran の絶対パス（子の作業ディレクトリを変えても見つかるように）。
    exe: []const u8,

    pub fn init(options: Options) !*Fixture {
        const gpa = std.testing.allocator;
        const self = try gpa.create(Fixture);
        errdefer gpa.destroy(self);
        self.tmp = std.testing.tmpDir(.{});
        errdefer self.tmp.cleanup();
        self.arena_state = std.heap.ArenaAllocator.init(gpa);
        errdefer self.arena_state.deinit();
        const a = self.arena_state.allocator();

        const root = try self.tmp.dir.realPathFileAlloc(io, ".", a);
        self.exe = try std.Io.Dir.cwd().realPathFileAlloc(io, test_options.cc_ran_exe, a);
        self.home = try std.fs.path.join(a, &.{ root, options.home_sub });
        self.db_path = try std.fmt.allocPrintSentinel(a, "{s}{c}cc-ran.db", .{ self.home, std.fs.path.sep }, 0);

        self.env = try std.testing.environ.createMap(gpa);
        errdefer self.env.deinit();
        _ = self.env.swapRemove("CLAUDE_CODE_DISABLE_1M_CONTEXT");
        try self.env.put("CC_RAN_HOME", self.home);
        try self.env.put("CLAUDE_CONFIG_DIR", try std.fs.path.join(a, &.{ root, "claude-config" }));
        try self.env.put("CC_RAN_DAEMON_MAX_RUNTIME_MS", try std.fmt.allocPrint(a, "{d}", .{options.daemon_max_runtime_ms}));

        if (options.suppress_daemon) {
            try self.tmp.dir.createDirPath(io, options.home_sub);
            var store = try Store.open(self.db_path, .read_write_create, 1_000);
            defer store.close();
            try store.ensureSchema();
            var conn = try Raw.open(self.db_path);
            defer conn.close();
            const sql = try std.fmt.allocPrintSentinel(a, "UPDATE monitor_state SET daemon_heartbeat_at = {d}", .{nowMs() + 3_600_000}, 0);
            try conn.mustExec(sql);
        }
        return self;
    }

    /// daemon が動いていれば終わるのを待ってから、一時ディレクトリを消す（Windows では開いたファイルを消せないため）。
    pub fn deinit(self: *Fixture) void {
        self.waitDaemonGone(15_000);
        self.env.deinit();
        self.tmp.cleanup();
        self.arena_state.deinit();
        std.testing.allocator.destroy(self);
    }

    pub fn arena(self: *Fixture) std.mem.Allocator {
        return self.arena_state.allocator();
    }

    /// 一時ディレクトリの中の絶対パス。
    pub fn path(self: *Fixture, sub_path: []const u8) ![]const u8 {
        const root = try self.tmp.dir.realPathFileAlloc(io, ".", self.arena());
        return std.fs.path.join(self.arena(), &.{ root, sub_path });
    }

    pub fn dbExists(self: *Fixture) bool {
        std.Io.Dir.cwd().access(io, self.db_path, .{}) catch return false;
        return true;
    }

    pub fn raw(self: *Fixture) !Raw {
        return Raw.open(self.db_path);
    }

    /// SQL の 1 行目の 1 列目（整数）。DB がない、または行がなければ null。
    pub fn int(self: *Fixture, sql: []const u8) ?i64 {
        if (!self.dbExists()) return null;
        var r = self.raw() catch return null;
        defer r.close();
        return r.int(sql) catch null;
    }

    pub fn text(self: *Fixture, sql: []const u8) ?[]const u8 {
        if (!self.dbExists()) return null;
        var r = self.raw() catch return null;
        defer r.close();
        return r.text(self.arena(), sql) catch null;
    }

    pub fn eventCount(self: *Fixture) i64 {
        return self.int("SELECT COUNT(*) FROM events") orelse 0;
    }

    pub fn daemonPid(self: *Fixture) ?i64 {
        return self.int("SELECT daemon_pid FROM monitor_state");
    }

    pub fn daemonAlive(self: *Fixture) bool {
        return (self.int("SELECT daemon_alive FROM v_monitor") orelse 0) == 1;
    }

    /// cond が true になるまで、最大 timeout_ms 待つ。なったら true。
    pub fn waitUntil(self: *Fixture, timeout_ms: i64, comptime cond: fn (*Fixture) bool) bool {
        const deadline = nowMs() + timeout_ms;
        while (true) {
            if (cond(self)) return true;
            if (nowMs() >= deadline) return false;
            sleepMs(50);
        }
    }

    /// monitor_state.daemon_pid のプロセスが終わるまで待つ。
    pub fn waitDaemonGone(self: *Fixture, timeout_ms: i64) void {
        const pid = self.daemonPid() orelse return;
        const deadline = nowMs() + timeout_ms;
        while (nowMs() < deadline) {
            const alive = cc_ran.platform.isAlive(pid) catch false;
            if (!alive) return;
            sleepMs(50);
        }
    }

    /// `cc-ran hook` を実行する。stdin に input を渡し、stdout と stderr をすべて読み、終わるのを待つ。
    pub fn runHook(self: *Fixture, input: []const u8) !RunResult {
        return self.runHookWith(input, .{});
    }

    pub const HookOptions = struct {
        cwd: ?[]const u8 = null,
        env: ?*const std.process.Environ.Map = null,
    };

    pub fn runHookWith(self: *Fixture, input: []const u8, options: HookOptions) !RunResult {
        const start = nowMs();
        var child = try std.process.spawn(io, .{
            .argv = &.{ self.exe, "hook" },
            .environ_map = options.env orelse &self.env,
            .cwd = if (options.cwd) |dir| .{ .path = dir } else .inherit,
            .stdin = .pipe,
            .stdout = .pipe,
            .stderr = .pipe,
            .create_no_window = true,
        });
        defer child.kill(io);
        return self.finish(&child, input, start);
    }

    /// `cc-ran <args...>` を実行する（stdin は空）。env が null なら fixture の環境変数。作業ディレクトリは一時ディレクトリ。
    pub fn runCli(self: *Fixture, args: []const []const u8, env: ?*const std.process.Environ.Map) !RunResult {
        const argv = try self.arena().alloc([]const u8, args.len + 1);
        argv[0] = self.exe;
        @memcpy(argv[1..], args);
        const start = nowMs();
        var child = try std.process.spawn(io, .{
            .argv = argv,
            .environ_map = env orelse &self.env,
            .cwd = .{ .path = try self.path(".") },
            .stdin = .pipe,
            .stdout = .pipe,
            .stderr = .pipe,
            .create_no_window = true,
        });
        defer child.kill(io);
        return self.finish(&child, "", start);
    }

    /// stdin に input を書いて閉じ、stdout と stderr を終わりまで読み、終了を待つ。
    pub fn finish(self: *Fixture, child: *std.process.Child, input: []const u8, start: i64) !RunResult {
        // 子が先に終わると書き込みは失敗する（読まずに終わる実装もある）。それは無視する。
        child.stdin.?.writeStreamingAll(io, input) catch {};
        child.stdin.?.close(io);
        child.stdin = null;

        const gpa = std.testing.allocator;
        var buffer: std.Io.File.MultiReader.Buffer(2) = undefined;
        var reader: std.Io.File.MultiReader = undefined;
        reader.init(gpa, io, buffer.toStreams(), &.{ child.stdout.?, child.stderr.? });
        defer reader.deinit();
        while (reader.fill(64, .none)) |_| {} else |err| switch (err) {
            error.EndOfStream => {},
            else => |e| return e,
        }
        try reader.checkAnyError();
        const term = try child.wait(io);
        const elapsed = nowMs() - start;
        const out = try self.arena().dupe(u8, reader.reader(0).buffered());
        const err_out = try self.arena().dupe(u8, reader.reader(1).buffered());
        return .{
            .exit_code = switch (term) {
                .exited => |code| code,
                else => null,
            },
            .stdout = out,
            .stderr = err_out,
            .elapsed_ms = elapsed,
        };
    }

    /// `cc-ran daemon` を起動する（終わるのは待たない）。stdio は捨てる。作業ディレクトリは一時ディレクトリ。
    pub fn spawnDaemon(self: *Fixture, env: ?*const std.process.Environ.Map) !std.process.Child {
        return std.process.spawn(io, .{
            .argv = &.{ self.exe, "daemon" },
            .environ_map = env orelse &self.env,
            .cwd = .{ .path = try self.path(".") },
            .stdin = .ignore,
            .stdout = .ignore,
            .stderr = .ignore,
            .create_no_window = true,
        });
    }

    /// 子プロセスの終了を待ち、終了コードと、start からの経過時間を返す。
    pub fn waitChild(child: *std.process.Child, start: i64) !struct { exit_code: ?u8, elapsed_ms: i64 } {
        const term = try child.wait(io);
        return .{
            .exit_code = switch (term) {
                .exited => |code| code,
                else => null,
            },
            .elapsed_ms = nowMs() - start,
        };
    }

    /// 環境変数を 1 つ変えた複製。呼び出し側が deinit する。
    pub fn envWith(self: *Fixture, key: []const u8, value: []const u8) !std.process.Environ.Map {
        var copy = try self.env.clone(std.testing.allocator);
        errdefer copy.deinit();
        try copy.put(key, value);
        return copy;
    }
};

/// hook-inputs/<name>.json の中身。
pub fn hookInput(arena: std.mem.Allocator, name: []const u8) ![]u8 {
    const sub_path = try std.fmt.allocPrint(arena, "fixtures/hook-inputs/{s}.json", .{name});
    return support.readContract(arena, sub_path);
}

/// Store を通さない、生の SQLite 接続。
pub const Raw = struct {
    db: ?*c.sqlite3,

    pub fn open(path: [:0]const u8) !Raw {
        var db: ?*c.sqlite3 = null;
        if (c.sqlite3_open_v2(path, &db, c.SQLITE_OPEN_READWRITE, null) != c.SQLITE_OK) {
            _ = c.sqlite3_close_v2(db);
            return error.RawOpenFailed;
        }
        _ = c.sqlite3_busy_timeout(db, 2_000);
        return .{ .db = db };
    }

    pub fn close(self: *Raw) void {
        _ = c.sqlite3_close_v2(self.db);
    }

    pub fn exec(self: *Raw, sql: [:0]const u8) c_int {
        return c.sqlite3_exec(self.db, sql, null, null, null);
    }

    pub fn mustExec(self: *Raw, sql: [:0]const u8) !void {
        const rc = self.exec(sql);
        if (rc != c.SQLITE_OK) {
            std.debug.print("exec failed ({d}): {s}\n", .{ rc, c.sqlite3_errmsg(self.db) });
            return error.RawExecFailed;
        }
    }

    fn prepare(self: *Raw, sql: []const u8) !?*c.sqlite3_stmt {
        var stmt: ?*c.sqlite3_stmt = null;
        if (c.sqlite3_prepare_v2(self.db, sql.ptr, @intCast(sql.len), &stmt, null) != c.SQLITE_OK) {
            return error.RawPrepareFailed;
        }
        return stmt;
    }

    /// 1 行目の 1 列目を整数で返す。NULL なら null。行がなければ error.NoRow。
    pub fn int(self: *Raw, sql: []const u8) !?i64 {
        const stmt = try self.prepare(sql);
        defer _ = c.sqlite3_finalize(stmt);
        if (c.sqlite3_step(stmt) != c.SQLITE_ROW) return error.NoRow;
        if (c.sqlite3_column_type(stmt, 0) == c.SQLITE_NULL) return null;
        return c.sqlite3_column_int64(stmt, 0);
    }

    pub fn text(self: *Raw, arena: std.mem.Allocator, sql: []const u8) !?[]const u8 {
        const stmt = try self.prepare(sql);
        defer _ = c.sqlite3_finalize(stmt);
        if (c.sqlite3_step(stmt) != c.SQLITE_ROW) return error.NoRow;
        const value = c.sqlite3_column_text(stmt, 0) orelse return null;
        const len: usize = @intCast(c.sqlite3_column_bytes(stmt, 0));
        return try arena.dupe(u8, value[0..len]);
    }
};
