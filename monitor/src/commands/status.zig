//! `cc-ran status`：セッションの一覧をテキストで出す（spec §1.4、plan Task 9）。
//!
//! - データディレクトリ（paths.dataDir）の `cc-ran.db` を **read_only** で開く。DB もデータディレクトリも作らない。
//! - DB がなければ、`データなし` で始まる案内を stdout に出して 0 を返す。
//! - 1 行に 1 セッション。順番は v_sessions の sort_rank の昇順（store.listSessionViews の順）。行の形：
//!   `<attention を 16 桁に左寄せ> <コンテキストを 4 桁に右寄せ><推定欄 5 桁>  <display_name>`
//!   - コンテキスト：context_ratio × 100 を四捨五入した整数に `%`（例 `42%`）。context_ratio が null なら `-`。
//!   - 推定欄：window_source が fallback なら ` 推定`、それ以外は空白 5 つ（列をそろえるため）。
//! - セッションが 0 件なら `セッションなし`。
//! - v_monitor.daemon_alive が 0 なら、最後に 1 行 `daemon: 停止中（表示は daemon が最後に処理した時点のものです。次の Hook で起動します）`。
//! - 出力は platform.writeText で stdout に書く（Windows のコンソールでも日本語が文字化けしない）。
//! - DB を読めなければ、理由を stderr（platform.writeText）に出して 1 を返す。

const std = @import("std");
const builtin = @import("builtin");
const paths = @import("../paths.zig");
const platform = @import("../platform/platform.zig");
const Store = @import("../store.zig").Store;

const busy_timeout_ms: i32 = 1_000;
const daemon_stopped = "daemon: 停止中（表示は daemon が最後に処理した時点のものです。次の Hook で起動します）\n";
const no_data = "データなし（まだ Hook を受け取っていません。`cc-ran doctor` で導入の状態を確かめられます）\n";

pub fn run(init: std.process.Init) u8 {
    const arena = init.arena.allocator();
    show(init) catch |err| {
        const message = std.fmt.allocPrint(arena, "cc-ran status: DB を読めません: {s}\n", .{@errorName(err)}) catch return 1;
        platform.writeText(init.io, arena, std.Io.File.stderr(), message) catch {};
        return 1;
    };
    return 0;
}

fn show(init: std.process.Init) !void {
    const io = init.io;
    const arena = init.arena.allocator();
    const stdout = std.Io.File.stdout();
    const data_dir = try paths.dataDir(arena, init.environ_map, builtin.os.tag);
    const db_path = try std.fmt.allocPrintSentinel(arena, "{s}{c}cc-ran.db", .{ data_dir, std.fs.path.sep }, 0);
    std.Io.Dir.cwd().access(io, db_path, .{}) catch |err| switch (err) {
        error.FileNotFound => return platform.writeText(io, arena, stdout, no_data),
        else => return err,
    };

    var store = try Store.open(db_path, .read_only, busy_timeout_ms);
    defer store.close();
    const views = try store.listSessionViews(arena);

    var out: std.ArrayList(u8) = .empty;
    if (views.len == 0) try out.appendSlice(arena, "セッションなし\n");
    for (views) |view| {
        const context = if (view.context_ratio) |ratio|
            try std.fmt.allocPrint(arena, "{d}%", .{@as(i64, @intFromFloat(@round(ratio * 100)))})
        else
            "-";
        const estimated = if (view.window_source == .fallback) " 推定" else "     ";
        try out.print(arena, "{s:<16} {s:>4}{s}  {s}\n", .{ @tagName(view.attention), context, estimated, view.display_name });
    }
    // daemon が止まっていると、一覧は最後に処理した時点のままになる。
    if (!try store.daemonAlive()) try out.appendSlice(arena, daemon_stopped);
    try platform.writeText(io, arena, stdout, out.items);
}
