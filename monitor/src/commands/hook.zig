//! `cc-ran hook`（spec §1.2、§1.3、§6.3）。Claude Code の Hook から呼ばれる。
//!
//! 必ず守ること：
//! - **どんな場合も 0 を返す。** エラーは外に出さない（exit 2 は Claude Code をブロックする）。
//! - **stdout と stderr に何も書かない。**
//! - 保存するのは hook_input.parse が取り出した許可リストの項目だけ。
//!
//! 処理の流れ：
//! 1. stdin を最後まで読む（上限 max_stdin_bytes。超えたら何もせず 0）。
//! 2. 受信時刻（UTC の epoch ミリ秒）と、環境変数 CLAUDE_CODE_DISABLE_1M_CONTEXT があるかどうかを添えて
//!    hook_input.parse。読めなければ何もせず 0。
//! 3. paths.dataDir でデータディレクトリを決めて作る（なければ。途中のディレクトリも）。作れなければ 0。
//! 4. `<データディレクトリ>/cc-ran.db` を read_write_create、busy_timeout 500ms で開き、ensureSchema、insertEvent。
//!    ロックが取れない（Busy）などで失敗したら、イベントを捨てて 0。
//! 5. heartbeatAge が null か daemon_restart_after_ms 以上なら、自分自身の実行ファイルを
//!    `daemon` の引数で platform.spawnDetached する（作業ディレクトリはデータディレクトリ）。
//!    起動に失敗しても 0。

const std = @import("std");
const builtin = @import("builtin");
const hook_input = @import("../hook_input.zig");
const paths = @import("../paths.zig");
const platform = @import("../platform/platform.zig");
const Store = @import("../store.zig").Store;

/// stdin から読む上限。これを超える入力は捨てる。
pub const max_stdin_bytes: usize = 16 * 1024 * 1024;
/// heartbeat がこれ以上古ければ（または記録がなければ）daemon を起動する。
pub const daemon_restart_after_ms: i64 = 10_000;
/// hook の busy_timeout。超えたらイベントを捨てる（spec §5.2）。
const busy_timeout_ms: i32 = 500;

/// 常に 0 を返す。
pub fn run(init: std.process.Init) u8 {
    record(init) catch {};
    return 0;
}

/// 上の流れの 1〜5。どこで失敗しても、呼び出し元がエラーを捨てる。
fn record(init: std.process.Init) !void {
    const io = init.io;
    const arena = init.arena.allocator();

    var buffer: [64 * 1024]u8 = undefined;
    var reader = std.Io.File.stdin().reader(io, &buffer);
    const input = try reader.interface.allocRemaining(arena, .limited(max_stdin_bytes));
    const now = std.Io.Clock.real.now(io).toMilliseconds();
    const disable_1m = init.environ_map.get("CLAUDE_CODE_DISABLE_1M_CONTEXT") != null;
    const row = try hook_input.parse(arena, input, now, disable_1m);

    const data_dir = try paths.dataDir(arena, init.environ_map, builtin.os.tag);
    try std.Io.Dir.cwd().createDirPath(io, data_dir);
    const db_path = try std.fmt.allocPrintSentinel(arena, "{s}{c}cc-ran.db", .{ data_dir, std.fs.path.sep }, 0);

    // DB は daemon を起動する前に閉じる。
    const start_daemon = blk: {
        var store = try Store.open(db_path, .read_write_create, busy_timeout_ms);
        defer store.close();
        try store.ensureSchema();
        try store.insertEvent(row);
        const age = try store.heartbeatAge(now) orelse break :blk true;
        break :blk age >= daemon_restart_after_ms;
    };
    if (start_daemon) {
        const exe = try std.process.executablePathAlloc(io, arena);
        try platform.spawnDetached(io, arena, &.{ exe, "daemon" }, data_dir);
    }
}
