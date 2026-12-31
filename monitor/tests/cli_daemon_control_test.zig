//! `cc-ran daemon stop` と `cc-ran daemon restart` のテスト。ビルドした本物の cc-ran を実行する（cli_support.zig）。
//! daemon は CC_RAN_DAEMON_MAX_RUNTIME_MS の時間で自分から終わるので、テストが失敗しても残り続けない。

const std = @import("std");
const cc_ran = @import("cc_ran");
const cli = @import("cli_support.zig");

const Fixture = cli.Fixture;
const Store = cc_ran.store.Store;
const io = cli.io;

const usage = "usage: cc-ran <hook|daemon [stop|restart]|status|doctor>\n";
const stopped = "daemon を止めました。\n";
const not_running = "daemon は動いていません。\n";

fn daemonPidRecorded(f: *Fixture) bool {
    return f.daemonPid() != null;
}

fn walSize(f: *Fixture) !u64 {
    const wal_path = try std.fmt.allocPrint(f.arena(), "{s}-wal", .{f.db_path});
    const stat = try std.Io.Dir.cwd().statFile(io, wal_path, .{});
    return stat.size;
}

/// DB を作り（heartbeat はなし）、閉じる。
fn createDb(f: *Fixture) !void {
    try f.tmp.dir.createDirPath(io, "home");
    var store = try Store.open(f.db_path, .read_write_create, 1_000);
    defer store.close();
    try store.ensureSchema();
}

/// monitor_state の持ち主を、テストのプロセス自身にする。proc_start が null なら本当の開始時刻を書く。
/// heartbeat は今。テストのプロセスは終わらないので「止まらない daemon」になる。
fn ownByThisProcess(f: *Fixture, proc_start: ?[]const u8) !i64 {
    const pid = try cc_ran.platform.currentPid();
    const start = proc_start orelse (try cc_ran.platform.processStart(f.arena(), pid)) orelse return error.NoProcStart;
    var raw = try f.raw();
    defer raw.close();
    const sql = try std.fmt.allocPrintSentinel(f.arena(),
        "UPDATE monitor_state SET daemon_pid = {d}, daemon_proc_start = '{s}', daemon_heartbeat_at = {d}",
        .{ pid, start, cli.nowMs() }, 0);
    try raw.mustExec(sql);
    return pid;
}

// ---------------------------------------------------------------------------
// stop
// ---------------------------------------------------------------------------

test "cli daemon stop: a running daemon exits cleanly" {
    const f = try Fixture.init(.{ .suppress_daemon = false, .daemon_max_runtime_ms = 20_000 });
    defer f.deinit();
    try f.tmp.dir.createDirPath(io, "home");
    // この接続を開いたままにして、最後の接続が閉じるときの自動の後始末で WAL が消えないようにする。
    var store = try Store.open(f.db_path, .read_write_create, 1_000);
    defer store.close();
    try store.ensureSchema();

    const start = cli.nowMs();
    var child = try f.spawnDaemon(null);
    defer child.kill(io);
    try std.testing.expect(f.waitUntil(8_000, daemonPidRecorded));
    const pid = f.daemonPid().?;

    const r = try f.runCli(&.{ "daemon", "stop" }, null);
    try std.testing.expectEqual(@as(?u8, 0), r.exit_code);
    try std.testing.expectEqualStrings(stopped, r.stdout);
    try std.testing.expectEqualStrings("", r.stderr);
    try std.testing.expect(r.elapsed_ms < 6_000);
    // 「止めました」と答えた時点で、daemon のプロセスはもう終わっている。
    try std.testing.expect(!(try cc_ran.platform.isAlive(pid)));

    const result = try Fixture.waitChild(&child, start);
    try std.testing.expectEqual(@as(?u8, 0), result.exit_code);
    // 最大実行時間（20 秒）より、ずっと前に終わっている。
    try std.testing.expect(result.elapsed_ms < 15_000);
    try std.testing.expectEqual(@as(u64, 0), try walSize(f));
    try std.testing.expectEqual(@as(?i64, null), f.daemonPid());
}

test "cli daemon stop: nothing running" {
    const f = try Fixture.init(.{ .suppress_daemon = false });
    defer f.deinit();
    try createDb(f);

    const r = try f.runCli(&.{ "daemon", "stop" }, null);
    try std.testing.expectEqual(@as(?u8, 0), r.exit_code);
    try std.testing.expectEqualStrings(not_running, r.stdout);
    try std.testing.expectEqualStrings("", r.stderr);
}

test "cli daemon stop: no database" {
    const f = try Fixture.init(.{ .suppress_daemon = false });
    defer f.deinit();

    const r = try f.runCli(&.{ "daemon", "stop" }, null);
    try std.testing.expectEqual(@as(?u8, 0), r.exit_code);
    try std.testing.expectEqualStrings(not_running, r.stdout);
    try std.testing.expect(!f.dbExists());
}

test "cli daemon stop: a second stop finds nothing running" {
    const f = try Fixture.init(.{ .suppress_daemon = false, .daemon_max_runtime_ms = 20_000 });
    defer f.deinit();
    const start = cli.nowMs();
    var child = try f.spawnDaemon(null);
    defer child.kill(io);
    try std.testing.expect(f.waitUntil(8_000, daemonPidRecorded));

    const first = try f.runCli(&.{ "daemon", "stop" }, null);
    try std.testing.expectEqualStrings(stopped, first.stdout);
    _ = try Fixture.waitChild(&child, start);

    const second = try f.runCli(&.{ "daemon", "stop" }, null);
    try std.testing.expectEqual(@as(?u8, 0), second.exit_code);
    try std.testing.expectEqualStrings(not_running, second.stdout);
}

test "cli daemon stop: a reused pid counts as gone" {
    const f = try Fixture.init(.{});
    defer f.deinit();
    // 記録された pid が、今は別のプロセス（開始時刻が違う）に使われている。
    _ = try ownByThisProcess(f, "not-this-process");

    const r = try f.runCli(&.{ "daemon", "stop" }, null);
    try std.testing.expectEqual(@as(?u8, 0), r.exit_code);
    try std.testing.expectEqualStrings(stopped, r.stdout);
    try std.testing.expect(r.elapsed_ms < 1_000);
}

test "cli daemon stop: a daemon that does not exit times out" {
    const f = try Fixture.init(.{});
    defer f.deinit();
    const pid = try ownByThisProcess(f, null);
    var env = try f.envWith("CC_RAN_DAEMON_CONTROL_TIMEOUT_MS", "1000");
    defer env.deinit();

    const r = try f.runCli(&.{ "daemon", "stop" }, &env);
    try std.testing.expectEqual(@as(?u8, 1), r.exit_code);
    try std.testing.expectEqualStrings("", r.stdout);
    const expected = try std.fmt.allocPrint(f.arena(), "daemon が止まりません（pid {d}）。\n", .{pid});
    try std.testing.expectEqualStrings(expected, r.stderr);
    try std.testing.expect(r.elapsed_ms < 3_000);
}

// ---------------------------------------------------------------------------
// 使い方
// ---------------------------------------------------------------------------

test "cli daemon: an unknown daemon argument prints usage" {
    const f = try Fixture.init(.{});
    defer f.deinit();
    const r = try f.runCli(&.{ "daemon", "foo" }, null);
    try std.testing.expectEqual(@as(?u8, 1), r.exit_code);
    try std.testing.expectEqualStrings("", r.stdout);
    try std.testing.expectEqualStrings(usage, r.stderr);
}

test "cli: usage lists daemon stop and restart" {
    const f = try Fixture.init(.{});
    defer f.deinit();
    const r = try f.runCli(&.{}, null);
    try std.testing.expectEqual(@as(?u8, 1), r.exit_code);
    try std.testing.expectEqualStrings(usage, r.stderr);
}

// ---------------------------------------------------------------------------
// restart
// ---------------------------------------------------------------------------

const restarted = "daemon を起動し直しました。\n";

test "cli daemon restart: a running daemon is replaced by a new one" {
    // 新しい daemon は Fixture の環境（最大 4 秒）を受け継いで、自分で終わる。
    const f = try Fixture.init(.{ .suppress_daemon = false, .daemon_max_runtime_ms = 4_000 });
    defer f.deinit();
    var long_env = try f.envWith("CC_RAN_DAEMON_MAX_RUNTIME_MS", "20000");
    defer long_env.deinit();
    const start = cli.nowMs();
    var child = try f.spawnDaemon(&long_env);
    defer child.kill(io);
    try std.testing.expect(f.waitUntil(8_000, daemonPidRecorded));
    const old_pid = f.daemonPid().?;

    const r = try f.runCli(&.{ "daemon", "restart" }, null);
    try std.testing.expectEqual(@as(?u8, 0), r.exit_code);
    try std.testing.expectEqualStrings(restarted, r.stdout);
    try std.testing.expectEqualStrings("", r.stderr);

    const new_pid = f.daemonPid() orelse return error.NoNewDaemon;
    try std.testing.expect(new_pid != old_pid);
    try std.testing.expect(f.daemonAlive());
    const result = try Fixture.waitChild(&child, start);
    try std.testing.expectEqual(@as(?u8, 0), result.exit_code);
    try std.testing.expect(result.elapsed_ms < 15_000);
}

test "cli daemon restart: it starts a daemon when none is running" {
    const f = try Fixture.init(.{ .suppress_daemon = false, .daemon_max_runtime_ms = 4_000 });
    defer f.deinit();
    try createDb(f);

    const r = try f.runCli(&.{ "daemon", "restart" }, null);
    try std.testing.expectEqual(@as(?u8, 0), r.exit_code);
    try std.testing.expectEqualStrings(restarted, r.stdout);
    try std.testing.expect(f.daemonAlive());
}

test "cli daemon restart: it starts a daemon when there is no database yet" {
    const f = try Fixture.init(.{ .suppress_daemon = false, .daemon_max_runtime_ms = 4_000 });
    defer f.deinit();

    const r = try f.runCli(&.{ "daemon", "restart" }, null);
    try std.testing.expectEqual(@as(?u8, 0), r.exit_code);
    try std.testing.expectEqualStrings(restarted, r.stdout);
    try std.testing.expect(f.daemonAlive());
}

test "cli daemon restart: a daemon that does not stop is not replaced" {
    const f = try Fixture.init(.{ .daemon_max_runtime_ms = 4_000 });
    defer f.deinit();
    const pid = try ownByThisProcess(f, null);
    var env = try f.envWith("CC_RAN_DAEMON_CONTROL_TIMEOUT_MS", "1000");
    defer env.deinit();

    const r = try f.runCli(&.{ "daemon", "restart" }, &env);
    try std.testing.expectEqual(@as(?u8, 1), r.exit_code);
    try std.testing.expectEqualStrings("", r.stdout);
    const expected = try std.fmt.allocPrint(f.arena(), "daemon が止まりません（pid {d}）。\n", .{pid});
    try std.testing.expectEqualStrings(expected, r.stderr);

    // 起動していれば 1 秒ほどで pid が記録されるので、少し待ってから確かめる。
    cli.sleepMs(1_500);
    try std.testing.expectEqual(@as(?i64, null), f.daemonPid());
}

test "cli daemon restart: a daemon that does not start in time is reported" {
    const f = try Fixture.init(.{ .suppress_daemon = false, .daemon_max_runtime_ms = 4_000 });
    defer f.deinit();
    try createDb(f);
    // 1 ミリ秒では、起動した daemon が heartbeat を書く前に上限を過ぎる。
    var env = try f.envWith("CC_RAN_DAEMON_CONTROL_TIMEOUT_MS", "1");
    defer env.deinit();

    const r = try f.runCli(&.{ "daemon", "restart" }, &env);
    try std.testing.expectEqual(@as(?u8, 1), r.exit_code);
    try std.testing.expectEqualStrings("", r.stdout);
    try std.testing.expectEqualStrings("daemon が起動しません。\n", r.stderr);
    // 起動した daemon は自分で終わる。deinit が終わるのを待てるよう、pid が記録されるまで待つ。
    _ = f.waitUntil(8_000, daemonPidRecorded);
}
