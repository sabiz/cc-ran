//! `cc-ran hook` のテスト。ビルドした本物の cc-ran を実行する（cli_support.zig）。
//! 「ガード」と書いたテストは、何もしないスケルトンでも通る（exit 0 と stdout が空を守り続けるためのもの）。

const std = @import("std");
const cc_ran = @import("cc_ran");
const support = @import("support.zig");
const cli = @import("cli_support.zig");

const Fixture = cli.Fixture;
const io = cli.io;

fn expectQuietSuccess(result: cli.RunResult) !void {
    try std.testing.expectEqual(@as(?u8, 0), result.exit_code);
    try std.testing.expectEqualStrings("", result.stdout);
    try std.testing.expectEqualStrings("", result.stderr);
}

fn hookInputNames(f: *Fixture) ![]const []const u8 {
    const names = try support.listContractFiles(f.arena(), "fixtures/hook-inputs", ".json");
    try std.testing.expect(names.len > 0);
    return names;
}

fn fixtureInput(f: *Fixture, file_name: []const u8) ![]const u8 {
    const sub_path = try std.fmt.allocPrint(f.arena(), "fixtures/hook-inputs/{s}", .{file_name});
    return support.readContract(f.arena(), sub_path);
}

fn daemonAliveAndSessionApplied(f: *Fixture) bool {
    return f.daemonAlive() and (f.int("SELECT COUNT(*) FROM sessions") orelse 0) >= 1;
}

fn daemonAlive(f: *Fixture) bool {
    return f.daemonAlive();
}

fn daemonPidRecorded(f: *Fixture) bool {
    return f.daemonPid() != null;
}

// ---------------------------------------------------------------------------
// 終了コード、出力、記録
// ---------------------------------------------------------------------------

test "cli hook: every fixture exits 0 with empty stdout and stderr and adds one event" {
    const f = try Fixture.init(.{});
    defer f.deinit();
    for (try hookInputNames(f), 1..) |name, i| {
        const result = try f.runHook(try fixtureInput(f, name));
        expectQuietSuccess(result) catch |err| {
            std.debug.print("fixture {s}: exit {?d}, stdout \"{s}\", stderr \"{s}\"\n", .{ name, result.exit_code, result.stdout, result.stderr });
            return err;
        };
        if (f.eventCount() != @as(i64, @intCast(i))) {
            std.debug.print("fixture {s}: expected {d} events, found {d}\n", .{ name, i, f.eventCount() });
            return error.TestExpectedEqual;
        }
    }
}

test "cli hook: bad input exits 0 with empty stdout (guard)" {
    const f = try Fixture.init(.{});
    defer f.deinit();
    const no_record = [_][]const u8{
        "{not json",
        "",
        "{\"hook_event_name\":\"Stop\",\"cwd\":\"/tmp\"}",
    };
    for (no_record) |input| {
        try expectQuietSuccess(try f.runHook(input));
    }
    try std.testing.expectEqual(@as(i64, 0), f.eventCount());

    // 10 MiB の JSON（本文に当たる巨大な値を持つ）。記録するかどうかは問わない。
    const big_len = 10 * 1024 * 1024;
    const head = "{\"session_id\":\"big\",\"hook_event_name\":\"PreToolUse\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"";
    const tail = "\"}}";
    const big = try f.arena().alloc(u8, head.len + big_len + tail.len);
    @memcpy(big[0..head.len], head);
    @memset(big[head.len .. head.len + big_len], 'a');
    @memcpy(big[head.len + big_len ..], tail);
    try expectQuietSuccess(try f.runHook(big));
}

/// DB がロックされているときの hook の上限。
const locked_hook_limit_ms: i64 = 2_000;

test "cli hook: a bad environment exits 0 with empty stdout (guard)" {
    const f = try Fixture.init(.{});
    defer f.deinit();
    const input = try cli.hookInput(f.arena(), "PreToolUse");

    // CC_RAN_HOME がファイルの下にあって作れない。
    try f.tmp.dir.writeFile(io, .{ .sub_path = "blocker", .data = "x" });
    var env = try f.envWith("CC_RAN_HOME", try f.path("blocker/home"));
    defer env.deinit();
    try expectQuietSuccess(try f.runHookWith(input, .{ .env = &env }));

    // 比べるための、ロックがないときの hook（プロセスの起動と終了にかかる時間の目安）。
    const baseline = try f.runHook(input);
    try expectQuietSuccess(baseline);
    const events_before = f.eventCount();

    // 別の接続が書き込みロックを持ったまま：busy_timeout（500ms）の後にイベントを捨てて、2 秒以内に終わる。
    // 見たいのは、止まらずに終わること（daemon の 5 秒の待ちを使ったり、待ち続けたりしない）。
    // 1 秒では、CI の macOS で待ちの寝過ごしとプロセスの起動の遅さが重なって超えることがあった（1018〜1118ms）。
    var raw = try f.raw();
    defer raw.close();
    try raw.mustExec("BEGIN IMMEDIATE");
    const result = try f.runHook(input);
    raw.mustExec("ROLLBACK") catch {};
    try expectQuietSuccess(result);
    if (result.elapsed_ms >= locked_hook_limit_ms) {
        std.debug.print("\nhook with the DB locked took {d} ms (without the lock: {d} ms)\n", .{ result.elapsed_ms, baseline.elapsed_ms });
    }
    try std.testing.expect(result.elapsed_ms < locked_hook_limit_ms);
    try std.testing.expectEqual(events_before, f.eventCount());
}

test "cli hook: the database and WAL never contain body text" {
    const f = try Fixture.init(.{});
    defer f.deinit();
    const names = try hookInputNames(f);
    for (names) |name| try expectQuietSuccess(try f.runHook(try fixtureInput(f, name)));
    try std.testing.expectEqual(@as(i64, @intCast(names.len)), f.eventCount());

    // 最後の hook の直後に、DB、WAL、共有メモリのファイルのバイト列全体を調べる。
    var checked: usize = 0;
    for ([_][]const u8{ "", "-wal", "-shm" }) |suffix| {
        const file_path = try std.fmt.allocPrint(f.arena(), "{s}{s}", .{ f.db_path, suffix });
        const bytes = std.Io.Dir.cwd().readFileAlloc(io, file_path, f.arena(), .limited(256 * 1024 * 1024)) catch |err| switch (err) {
            error.FileNotFound => continue,
            else => return err,
        };
        checked += 1;
        if (std.mem.indexOf(u8, bytes, "CCRAN_SECRET_SENTINEL_") != null) {
            std.debug.print("body text found in cc-ran.db{s}\n", .{suffix});
            return error.TestUnexpectedResult;
        }
    }
    try std.testing.expect(checked >= 1);
}

test "cli hook: disable_1m follows CLAUDE_CODE_DISABLE_1M_CONTEXT" {
    const f = try Fixture.init(.{});
    defer f.deinit();
    const input = try cli.hookInput(f.arena(), "PreToolUse");

    var env = try f.envWith("CLAUDE_CODE_DISABLE_1M_CONTEXT", "1");
    defer env.deinit();
    try expectQuietSuccess(try f.runHookWith(input, .{ .env = &env }));
    try expectQuietSuccess(try f.runHook(input));

    try std.testing.expectEqual(@as(?i64, 1), f.int("SELECT disable_1m FROM events ORDER BY seq LIMIT 1"));
    try std.testing.expectEqual(@as(?i64, 0), f.int("SELECT disable_1m FROM events ORDER BY seq DESC LIMIT 1"));
}

// ---------------------------------------------------------------------------
// daemon の起動
// ---------------------------------------------------------------------------

test "cli hook: a non-ASCII CC_RAN_HOME works, including the daemon" {
    const f = try Fixture.init(.{ .home_sub = "データ ホーム/cc-ran", .suppress_daemon = false });
    defer f.deinit();
    try expectQuietSuccess(try f.runHook(try cli.hookInput(f.arena(), "PreToolUse")));
    try std.testing.expectEqual(@as(i64, 1), f.eventCount());
    try std.testing.expect(f.waitUntil(8_000, daemonAliveAndSessionApplied));
}

test "cli hook: a stale heartbeat starts the daemon, which applies the event" {
    const f = try Fixture.init(.{ .suppress_daemon = false });
    defer f.deinit();
    const input = try cli.hookInput(f.arena(), "PreToolUse");
    try expectQuietSuccess(try f.runHook(input));

    try std.testing.expect(f.waitUntil(8_000, daemonAliveAndSessionApplied));
    try std.testing.expectEqualStrings("working", f.text("SELECT attention FROM v_sessions").?);
}

test "cli hook: concurrent hooks leave exactly one daemon, and a fresh heartbeat starts no other" {
    const f = try Fixture.init(.{ .suppress_daemon = false, .daemon_max_runtime_ms = 6_000 });
    defer f.deinit();
    const input = try cli.hookInput(f.arena(), "PreToolUse");

    // 5 個の hook を同時に動かす。それぞれ daemon を起動しうるが、ロックを取れるのは 1 つだけ。
    var children: [5]std.process.Child = undefined;
    const start = cli.nowMs();
    for (&children) |*child| {
        child.* = try std.process.spawn(io, .{
            .argv = &.{ f.exe, "hook" },
            .environ_map = &f.env,
            .stdin = .pipe,
            .stdout = .pipe,
            .stderr = .pipe,
            .create_no_window = true,
        });
    }
    for (&children) |*child| {
        defer child.kill(io);
        try expectQuietSuccess(try f.finish(child, input, start));
    }

    try std.testing.expect(f.waitUntil(8_000, daemonPidRecorded));
    const first = f.daemonPid().?;
    cli.sleepMs(2_500);
    try std.testing.expectEqual(@as(?i64, first), f.daemonPid());
    try std.testing.expect(f.daemonAlive());

    try expectQuietSuccess(try f.runHook(input));
    cli.sleepMs(1_000);
    try std.testing.expectEqual(@as(?i64, first), f.daemonPid());
}

test "cli hook: the hook returns within 1 second even when it starts the daemon" {
    const f = try Fixture.init(.{ .suppress_daemon = false });
    defer f.deinit();
    // stdout と stderr を終わりまで読むので、daemon がパイプを掴んでいると、daemon が終わるまで返らない。
    const result = try f.runHook(try cli.hookInput(f.arena(), "PreToolUse"));
    try expectQuietSuccess(result);
    try std.testing.expect(result.elapsed_ms < 1_000);
    try std.testing.expect(f.waitUntil(8_000, daemonAlive));
}

test "cli hook: the daemon does not hold the hook's working directory" {
    const f = try Fixture.init(.{ .suppress_daemon = false });
    defer f.deinit();
    try f.tmp.dir.createDirPath(io, "project");
    const result = try f.runHookWith(try cli.hookInput(f.arena(), "PreToolUse"), .{ .cwd = try f.path("project") });
    try expectQuietSuccess(result);
    try std.testing.expect(f.waitUntil(8_000, daemonAlive));

    // daemon が動いている間に、プロジェクトのフォルダを消せる（Windows では作業ディレクトリのフォルダは消せない）。
    try f.tmp.dir.deleteTree(io, "project");
    try std.testing.expectError(error.FileNotFound, f.tmp.dir.access(io, "project", .{}));
    try std.testing.expect(f.daemonAlive());
}
