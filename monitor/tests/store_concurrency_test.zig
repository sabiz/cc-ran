//! 最初の接触の競合（Review Focus 3）。複数の hook が同時に空の DB に触っても、
//! スキーマの適用とイベントが失われないことを確かめる。

const std = @import("std");
const cc_ran = @import("cc_ran");

const c = cc_ran.sqlite_c;
const Store = cc_ran.store.Store;

const thread_count = 8;
const inserts_per_thread = 50;
/// Busy の再試行の上限。これを超えたら、ロックが永久に取れないものとして失敗にする。
const max_attempts = 1_000;

const Shared = struct {
    path: [:0]const u8,
    /// 全スレッドがそろってから一斉に始めるための数。
    ready: std.atomic.Value(u32) = .init(0),
    first_error: std.atomic.Value(?*const anyerror) = .init(null),
    errors: [thread_count]anyerror = undefined,
};

/// error.Busy の間だけ、上限まで繰り返す。
fn retryBusy(store: *Store, comptime func: anytype, args: anytype) anyerror!void {
    var attempts: usize = 0;
    while (true) : (attempts += 1) {
        @call(.auto, func, .{store} ++ args) catch |err| {
            // スケルトンのエラー集合には Busy がないので、anyerror にしてから比べる。
            const any_err: anyerror = err;
            if (any_err == error.Busy and attempts < max_attempts) continue;
            return any_err;
        };
        return;
    }
}

fn run(shared: *Shared, index: usize) !void {
    _ = shared.ready.fetchAdd(1, .seq_cst);
    while (shared.ready.load(.seq_cst) < thread_count) std.atomic.spinLoopHint();

    var store = try Store.open(shared.path, .read_write_create, 500);
    defer store.close();
    try retryBusy(&store, Store.ensureSchema, .{});

    var session_buf: [32]u8 = undefined;
    const session_id = try std.fmt.bufPrint(&session_buf, "thread-{d}", .{index});
    for (0..inserts_per_thread) |i| {
        const row: cc_ran.model.EventRow = .{ .received_at = @intCast(i), .session_id = session_id, .event = "PreToolUse" };
        try retryBusy(&store, Store.insertEvent, .{row});
    }
}

fn worker(shared: *Shared, index: usize) void {
    run(shared, index) catch |err| {
        shared.errors[index] = err;
        _ = shared.first_error.cmpxchgStrong(null, &shared.errors[index], .seq_cst, .seq_cst);
    };
}

/// 1 行目の 1 列目の整数。
fn queryInt(db: ?*c.sqlite3, sql: []const u8) !i64 {
    var stmt: ?*c.sqlite3_stmt = null;
    if (c.sqlite3_prepare_v2(db, sql.ptr, @intCast(sql.len), &stmt, null) != c.SQLITE_OK) return error.RawPrepareFailed;
    defer _ = c.sqlite3_finalize(stmt);
    if (c.sqlite3_step(stmt) != c.SQLITE_ROW) return error.NoRow;
    return c.sqlite3_column_int64(stmt, 0);
}

test "store concurrency: 8 threads applying the schema and inserting into an empty database lose nothing" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try std.fmt.allocPrintSentinel(std.testing.allocator, ".zig-cache/tmp/{s}/cc-ran.db", .{&tmp.sub_path}, 0);
    defer std.testing.allocator.free(path);

    var shared: Shared = .{ .path = path };
    var threads: [thread_count]std.Thread = undefined;
    var spawned: usize = 0;
    defer for (threads[0..spawned]) |thread| thread.join();
    for (&threads, 0..) |*thread, index| {
        thread.* = try std.Thread.spawn(.{}, worker, .{ &shared, index });
        spawned += 1;
    }
    for (threads[0..spawned]) |thread| thread.join();
    spawned = 0;

    if (shared.first_error.load(.seq_cst)) |err| {
        std.debug.print("a worker failed: {t}\n", .{err.*});
        return err.*;
    }

    var db: ?*c.sqlite3 = null;
    defer _ = c.sqlite3_close_v2(db);
    try std.testing.expectEqual(c.SQLITE_OK, c.sqlite3_open_v2(path, &db, c.SQLITE_OPEN_READONLY, null));
    try std.testing.expectEqual(@as(i64, 1), try queryInt(db, "PRAGMA user_version"));
    try std.testing.expectEqual(@as(i64, thread_count * inserts_per_thread), try queryInt(db, "SELECT COUNT(*) FROM events"));
    try std.testing.expectEqual(@as(i64, thread_count * inserts_per_thread), try queryInt(db, "SELECT COUNT(DISTINCT seq) FROM events"));
    try std.testing.expectEqual(@as(i64, thread_count), try queryInt(db, "SELECT COUNT(DISTINCT session_id) FROM events"));
    try std.testing.expectEqual(@as(i64, 1), try queryInt(db, "SELECT COUNT(*) FROM monitor_state"));
    // どのスレッドのイベントも 50 件ずつそろっている。
    try std.testing.expectEqual(@as(i64, 0), try queryInt(db,
        \\SELECT COUNT(*) FROM (SELECT session_id FROM events GROUP BY session_id HAVING COUNT(*) <> 50)
    ));
}

comptime {
    std.testing.refAllDecls(cc_ran.store);
}
