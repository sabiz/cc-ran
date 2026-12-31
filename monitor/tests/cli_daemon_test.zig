//! `cc-ran daemon` のテスト。ビルドした本物の cc-ran を実行する（cli_support.zig）。
//! daemon は CC_RAN_DAEMON_MAX_RUNTIME_MS の時間で自分から終わる。

const std = @import("std");
const cc_ran = @import("cc_ran");
const cli = @import("cli_support.zig");

const Fixture = cli.Fixture;
const Store = cc_ran.store.Store;
const io = cli.io;

fn daemonPidRecorded(f: *Fixture) bool {
    return f.daemonPid() != null;
}

fn heartbeatAt(f: *Fixture) ?i64 {
    return f.int("SELECT daemon_heartbeat_at FROM monitor_state");
}

fn walSize(f: *Fixture) !u64 {
    const wal_path = try std.fmt.allocPrint(f.arena(), "{s}-wal", .{f.db_path});
    const stat = try std.Io.Dir.cwd().statFile(io, wal_path, .{});
    return stat.size;
}

test "cli daemon: it ticks at start and exits after CC_RAN_DAEMON_MAX_RUNTIME_MS" {
    const f = try Fixture.init(.{ .suppress_daemon = false, .daemon_max_runtime_ms = 1_500 });
    defer f.deinit();
    {
        try f.tmp.dir.createDirPath(io, "home");
        var store = try Store.open(f.db_path, .read_write_create, 1_000);
        defer store.close();
        try store.ensureSchema();
        try store.insertEvent(.{ .received_at = cli.nowMs(), .session_id = "s1", .event = "PreToolUse", .disable_1m = false });
    }

    const start = cli.nowMs();
    var child = try f.spawnDaemon(null);
    defer child.kill(io);
    const result = try Fixture.waitChild(&child, start);

    try std.testing.expectEqual(@as(?u8, 0), result.exit_code);
    try std.testing.expect(result.elapsed_ms >= 1_400);
    try std.testing.expect(result.elapsed_ms < 6_000);
    try std.testing.expectEqualStrings("working", f.text("SELECT attention FROM v_sessions WHERE session_id = 's1'") orelse "<no row>");
    try std.testing.expectEqual(@as(?i64, 1), f.int("SELECT last_processed_seq FROM monitor_state"));
}

test "cli daemon: a second daemon exits immediately" {
    const f = try Fixture.init(.{ .suppress_daemon = false, .daemon_max_runtime_ms = 6_000 });
    defer f.deinit();
    var first = try f.spawnDaemon(null);
    defer first.kill(io);
    try std.testing.expect(f.waitUntil(8_000, daemonPidRecorded));
    const owner = f.daemonPid().?;

    const start = cli.nowMs();
    var second = try f.spawnDaemon(null);
    defer second.kill(io);
    const result = try Fixture.waitChild(&second, start);
    try std.testing.expectEqual(@as(?u8, 0), result.exit_code);
    try std.testing.expect(result.elapsed_ms < 1_000);
    try std.testing.expectEqual(@as(?i64, owner), f.daemonPid());

    const first_result = try Fixture.waitChild(&first, start);
    try std.testing.expectEqual(@as(?u8, 0), first_result.exit_code);
}

test "cli daemon: it exits when the lock is lost" {
    const f = try Fixture.init(.{ .suppress_daemon = false, .daemon_max_runtime_ms = 10_000 });
    defer f.deinit();
    const start = cli.nowMs();
    var child = try f.spawnDaemon(null);
    defer child.kill(io);
    try std.testing.expect(f.waitUntil(8_000, daemonPidRecorded));

    // 別の daemon がロックを奪ったことにする（存在しない pid）。次の heartbeat で気づいて終わる。
    var raw = try f.raw();
    defer raw.close();
    try raw.mustExec("UPDATE monitor_state SET daemon_pid = 999999999");
    const result = try Fixture.waitChild(&child, start);
    try std.testing.expectEqual(@as(?u8, 0), result.exit_code);
    try std.testing.expect(result.elapsed_ms < 6_000);
}

test "cli daemon: it writes heartbeats" {
    const f = try Fixture.init(.{ .suppress_daemon = false, .daemon_max_runtime_ms = 6_000 });
    defer f.deinit();
    const start = cli.nowMs();
    var child = try f.spawnDaemon(null);
    defer child.kill(io);
    try std.testing.expect(f.waitUntil(8_000, daemonPidRecorded));
    const first = heartbeatAt(f).?;
    try std.testing.expect(f.daemonAlive());

    const deadline = cli.nowMs() + 4_000;
    while (true) {
        if ((heartbeatAt(f) orelse first) > first) break;
        if (cli.nowMs() >= deadline) return error.HeartbeatNotUpdated;
        cli.sleepMs(50);
    }
    _ = try Fixture.waitChild(&child, start);
}

test "cli daemon: it checkpoints the WAL on exit" {
    const f = try Fixture.init(.{ .suppress_daemon = false, .daemon_max_runtime_ms = 1_500 });
    defer f.deinit();
    try f.tmp.dir.createDirPath(io, "home");
    // この接続を開いたままにして、最後の接続が閉じるときの自動の後始末で WAL が消えないようにする。
    var store = try Store.open(f.db_path, .read_write_create, 1_000);
    defer store.close();
    try store.ensureSchema();
    for (0..50) |i| {
        try store.insertEvent(.{ .received_at = cli.nowMs() + @as(i64, @intCast(i)), .session_id = "s1", .event = "PreToolUse", .disable_1m = false });
    }
    try std.testing.expect(try walSize(f) > 0);

    const start = cli.nowMs();
    var child = try f.spawnDaemon(null);
    defer child.kill(io);
    const result = try Fixture.waitChild(&child, start);
    try std.testing.expectEqual(@as(?u8, 0), result.exit_code);
    try std.testing.expectEqual(@as(u64, 0), try walSize(f));
}

fn endedRowCount(f: *Fixture) ?i64 {
    return f.int("SELECT COUNT(*) FROM sessions WHERE session_id = 's-ended'");
}

fn endedRowGone(f: *Fixture) bool {
    return endedRowCount(f) == 0;
}

test "cli daemon: a changed config.json applies without restart" {
    const f = try Fixture.init(.{ .suppress_daemon = false, .daemon_max_runtime_ms = 15_000 });
    defer f.deinit();
    const now = cli.nowMs();
    {
        try f.tmp.dir.createDirPath(io, "home");
        var store = try Store.open(f.db_path, .read_write_create, 1_000);
        defer store.close();
        try store.ensureSchema();
        // 1 分前に終わったセッション。既定の endedGraceSeconds（300 秒）では、まだ消えない。
        try store.upsertSession(.{
            .session_id = "s-ended",
            .display_name = "ended",
            .attention = .ended,
            .attention_since = now - 60_000,
            .last_activity_at = now,
            .ended_at = now - 60_000,
            .sort_rank = 0,
        });
    }

    var child = try f.spawnDaemon(null);
    defer child.kill(io);
    try std.testing.expect(f.waitUntil(8_000, daemonPidRecorded));
    cli.sleepMs(3_000);
    try std.testing.expectEqual(@as(?i64, 1), endedRowCount(f));

    // 再起動せずに、猶予を 30 秒にする。次の tick（2 秒ごと）で読み直して消す。
    try f.tmp.dir.writeFile(io, .{ .sub_path = "home/config.json", .data = "{\"endedGraceSeconds\": 30}" });
    try std.testing.expect(f.waitUntil(5_000, endedRowGone));

    // 早めに終わらせる（止める印）。
    var raw = try f.raw();
    defer raw.close();
    try raw.mustExec("UPDATE monitor_state SET daemon_pid = NULL, daemon_heartbeat_at = NULL");
    _ = try Fixture.waitChild(&child, now);
}
