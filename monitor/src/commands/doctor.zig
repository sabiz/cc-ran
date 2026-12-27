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
const builtin = @import("builtin");
const paths = @import("../paths.zig");
const platform = @import("../platform/platform.zig");
const store_mod = @import("../store.zig");
const Store = store_mod.Store;

const busy_timeout_ms: i32 = 1_000;
const exe_name = if (builtin.os.tag == .windows) "cc-ran.exe" else "cc-ran";
const path_separator: u8 = if (builtin.os.tag == .windows) ';' else ':';
const install_place = if (builtin.os.tag == .windows) "%LOCALAPPDATA%\\cc-ran\\bin" else "~/.local/bin";
const install_steps =
    \\プラグインが導入されていないようです。Claude Code で次の 2 つを実行してください。
    \\  /plugin marketplace add sabiz/cc-ran
    \\  /plugin install cc-ran@cc-ran
    \\
;

pub fn run(init: std.process.Init) u8 {
    diagnose(init) catch {};
    return 0;
}

/// DB のファイルを読み書きで開けるか。
const DbFile = enum { writable, not_writable, missing };

fn exists(io: std.Io, path: []const u8) bool {
    std.Io.Dir.cwd().access(io, path, .{}) catch return false;
    return true;
}

/// 読み書きで開いて、すぐ閉じる。何も書かない。
fn probeDbFile(io: std.Io, db_path: []const u8) DbFile {
    const file = std.Io.Dir.cwd().openFile(io, db_path, .{ .mode = .read_write }) catch |err| switch (err) {
        error.FileNotFound => return .missing,
        else => return .not_writable,
    };
    file.close(io);
    return .writable;
}

/// read_only の接続で v_monitor と last_hook_at を読む。
fn readMonitor(db_path: [:0]const u8) !store_mod.MonitorView {
    var store = try Store.open(db_path, .read_only, busy_timeout_ms);
    defer store.close();
    return store.monitorView();
}

/// UTC の ISO 8601（例 2027-01-15T08:00:00Z）。
fn formatUtc(arena: std.mem.Allocator, ms: i64) ![]u8 {
    const seconds: u64 = @intCast(@max(@divFloor(ms, 1000), 0));
    const epoch_seconds: std.time.epoch.EpochSeconds = .{ .secs = seconds };
    const year_day = epoch_seconds.getEpochDay().calculateYearDay();
    const month_day = year_day.calculateMonthDay();
    const day_seconds = epoch_seconds.getDaySeconds();
    return std.fmt.allocPrint(arena, "{d:0>4}-{d:0>2}-{d:0>2}T{d:0>2}:{d:0>2}:{d:0>2}Z", .{
        year_day.year,
        month_day.month.numeric(),
        month_day.day_index + 1,
        day_seconds.getHoursIntoDay(),
        day_seconds.getMinutesIntoHour(),
        day_seconds.getSecondsIntoMinute(),
    });
}

/// PATH の各ディレクトリから cc-ran を探す。最初に見つかったパス。
fn findOnPath(io: std.Io, arena: std.mem.Allocator, env: *const std.process.Environ.Map) !?[]const u8 {
    const value = env.get("PATH") orelse return null;
    var it = std.mem.splitScalar(u8, value, path_separator);
    while (it.next()) |entry| {
        const dir = std.mem.trim(u8, entry, " \"");
        if (dir.len == 0) continue;
        const candidate = try std.fs.path.join(arena, &.{ dir, exe_name });
        if (exists(io, candidate)) return candidate;
    }
    return null;
}

fn diagnose(init: std.process.Init) !void {
    const io = init.io;
    const arena = init.arena.allocator();
    var out: std.ArrayList(u8) = .empty;

    const data_dir = try paths.dataDir(arena, init.environ_map, builtin.os.tag);
    const db_path = try std.fmt.allocPrintSentinel(arena, "{s}{c}cc-ran.db", .{ data_dir, std.fs.path.sep }, 0);
    try out.print(arena, "データディレクトリ: {s}{s}\n", .{ data_dir, if (exists(io, data_dir)) "" else "（まだありません）" });

    const db_file = probeDbFile(io, db_path);
    try out.print(arena, "DB: {s}{s}\n", .{ db_path, switch (db_file) {
        .writable => "（書き込み可）",
        .not_writable => "（書き込めません）",
        .missing => "（まだありません）",
    } });

    // DB を読めないときは Hook の受信が分からないので、導入手順は出さない。
    var show_install_steps = true;
    if (db_file == .missing) {
        try out.appendSlice(arena, "daemon: 停止中（次の Hook で起動します）\nHook の受信: なし\n");
    } else if (readMonitor(db_path)) |view| {
        try out.appendSlice(arena, if (view.daemon_alive) "daemon: 動作中\n" else "daemon: 停止中（次の Hook で起動します）\n");
        if (view.last_hook_at) |at| {
            try out.print(arena, "Hook の受信: あり（最後: {s}）\n", .{try formatUtc(arena, at)});
        } else if (view.hooks_seen) {
            try out.appendSlice(arena, "Hook の受信: あり（最後: daemon の処理待ち）\n");
        } else {
            try out.appendSlice(arena, "Hook の受信: なし\n");
        }
        show_install_steps = !view.hooks_seen;
    } else |err| {
        try out.print(arena, "daemon: 不明（DB を読めません: {s}）\nHook の受信: 不明（DB を読めません: {s}）\n", .{ @errorName(err), @errorName(err) });
        show_install_steps = false;
    }

    if (try findOnPath(io, arena, init.environ_map)) |found| {
        try out.print(arena, "PATH: {s}\n", .{found});
    } else {
        try out.appendSlice(arena, "PATH: cc-ran が見つかりません。" ++ install_place ++ " に置いて、PATH に追加してください。\n");
    }
    if (show_install_steps) try out.appendSlice(arena, install_steps);

    try platform.writeText(io, arena, std.Io.File.stdout(), out.items);
}
