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
const builtin = @import("builtin");
const paths = @import("../paths.zig");
const platform = @import("../platform/platform.zig");
const Store = @import("../store.zig").Store;
const tick = @import("../daemon/tick.zig");
const context = @import("../context.zig");
const config_mod = @import("../config.zig");

/// tick と heartbeat の間隔（spec §9 の 2 秒）。
pub const tick_interval_ms: i64 = 2_000;
/// daemon の busy_timeout。hook の短い書き込みを待つ。
pub const busy_timeout_ms: i32 = 5_000;
/// config.json を読む上限。
const max_config_bytes: usize = 1024 * 1024;

/// 終了コード：正常終了とロックが取れなかった場合は 0、DB を開けなかった場合は 1。
pub fn run(init: std.process.Init) u8 {
    return serve(init) catch 1;
}

fn nowMs(io: std.Io) i64 {
    return std.Io.Clock.real.now(io).toMilliseconds();
}

/// 本物の生存確認。エラーは「生きている」「分からない」として扱う（誤って ended にしないため）。
const PlatformProber = struct {
    var unused: u8 = 0;

    fn prober() tick.Prober {
        return .{ .ctx = &unused, .isAlive = isAlive, .processStart = processStart };
    }

    fn isAlive(_: *anyopaque, pid: i64) bool {
        return platform.isAlive(pid) catch true;
    }

    fn processStart(_: *anyopaque, gpa: std.mem.Allocator, pid: i64) ?[]u8 {
        return platform.processStart(gpa, pid) catch null;
    }
};

/// CC_RAN_DAEMON_MAX_RUNTIME_MS。正の整数でなければ null（無期限）。
fn maxRuntimeMs(env: *const std.process.Environ.Map) ?i64 {
    const text = env.get("CC_RAN_DAEMON_MAX_RUNTIME_MS") orelse return null;
    const value = std.fmt.parseInt(i64, text, 10) catch return null;
    return if (value > 0) value else null;
}

/// `<データディレクトリ>/config.json`。読めなければ既定値。
fn loadConfig(io: std.Io, arena: std.mem.Allocator, data_dir: []const u8) !config_mod.Config {
    const config_path = try std.fmt.allocPrint(arena, "{s}{c}config.json", .{ data_dir, std.fs.path.sep });
    const bytes = std.Io.Dir.cwd().readFileAlloc(io, config_path, arena, .limited(max_config_bytes)) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return .{},
    };
    return config_mod.parse(arena, bytes);
}

fn serve(init: std.process.Init) !u8 {
    const io = init.io;
    const arena = init.arena.allocator();
    const started_at = nowMs(io);
    const max_runtime_ms = maxRuntimeMs(init.environ_map);

    const data_dir = try paths.dataDir(arena, init.environ_map, builtin.os.tag);
    try std.Io.Dir.cwd().createDirPath(io, data_dir);
    const db_path = try std.fmt.allocPrintSentinel(arena, "{s}{c}cc-ran.db", .{ data_dir, std.fs.path.sep }, 0);

    var store = try Store.open(db_path, .read_write_create, busy_timeout_ms);
    defer store.close();
    try store.ensureSchema();

    const pid = try platform.currentPid();
    const proc_start = platform.processStart(arena, pid) catch null;
    if (!try store.tryAcquireDaemonLock(pid, proc_start, nowMs(io))) return 0;
    // close より先に走る（defer は逆順）。
    defer store.checkpoint() catch {};

    const config = try loadConfig(io, arena, data_dir);
    var ctx: tick.Context = .{
        .io = io,
        .gpa = init.gpa,
        .store = &store,
        .sessions_dir = try paths.sessionsDir(arena, init.environ_map, builtin.os.tag),
        .table = try context.ModelTable.parse(arena, @embedFile("models_json")),
        .config = &config,
        .prober = PlatformProber.prober(),
        .daemon_pid = pid,
    };

    tick.tick(&ctx, nowMs(io)) catch {};
    while (true) {
        // 次の回まで待つ。最大実行時間があれば、その時刻を越えて待たない。
        var wait_ms = tick_interval_ms;
        if (max_runtime_ms) |limit| {
            const remaining = started_at + limit - nowMs(io);
            if (remaining <= 0) break;
            wait_ms = @min(wait_ms, remaining);
        }
        io.sleep(.fromMilliseconds(wait_ms), .awake) catch break;
        if (max_runtime_ms) |limit| {
            if (nowMs(io) - started_at >= limit) break;
        }

        const now = nowMs(io);
        // false はロックを奪われたということ。エラー（Busy など）のときは続ける。
        if (!(store.heartbeat(pid, now) catch true)) break;
        tick.tick(&ctx, now) catch {};
    }
    return 0;
}
