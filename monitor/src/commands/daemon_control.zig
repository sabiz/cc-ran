//! `cc-ran daemon stop` と `cc-ran daemon restart`（設計メモ docs/specs/2026-12-31-cc-ran-daemon-control-design.md）。
//!
//! 止め方：store.requestDaemonStop で monitor_state の daemon_pid を消す（止める印）。daemon の次の heartbeat は
//! pid が合わずに失敗し、daemon は今ある終了処理（checkpoint → close）を通って自分で終わる。プロセスは殺さない。
//!
//! - 待つ上限は controlTimeoutMs（CC_RAN_DAEMON_CONTROL_TIMEOUT_MS、既定 10 秒）。
//! - 終了コードは 0 と 1 だけ。成功は stdout、失敗は stderr に、日本語の 1 行を出す。

const std = @import("std");
const builtin = @import("builtin");
const paths = @import("../paths.zig");
const platform = @import("../platform/platform.zig");
const store_mod = @import("../store.zig");

const Store = store_mod.Store;
const DaemonOwner = store_mod.DaemonOwner;

/// 待つ上限の既定値（設計メモの 10 秒）。
pub const default_timeout_ms: i64 = 10_000;

/// 生存を確かめる間隔。
const poll_interval_ms: i64 = 200;
/// DB の busy_timeout（daemon と同じ）。
const busy_timeout_ms: i32 = 5_000;

/// CC_RAN_DAEMON_CONTROL_TIMEOUT_MS。正の整数でなければ default_timeout_ms。テストで短くする。
pub fn controlTimeoutMs(env: *const std.process.Environ.Map) i64 {
    const text = env.get("CC_RAN_DAEMON_CONTROL_TIMEOUT_MS") orelse return default_timeout_ms;
    const value = std.fmt.parseInt(i64, text, 10) catch return default_timeout_ms;
    return if (value > 0) value else default_timeout_ms;
}

/// owner のプロセスが終わるか、開始時刻が owner.proc_start と違えば（pid の使い回し）true。上限を過ぎたら false。
pub fn waitGone(io: std.Io, gpa: std.mem.Allocator, owner: DaemonOwner, timeout_ms: i64) bool {
    const deadline = nowMs(io) + timeout_ms;
    while (true) {
        if (isGone(gpa, owner)) return true;
        if (nowMs(io) >= deadline) return false;
        io.sleep(.fromMilliseconds(poll_interval_ms), .awake) catch return false;
    }
}

/// 分からないとき（エラー、開始時刻が取れない）は「まだ動いている」とみなして待ち続ける。
fn isGone(gpa: std.mem.Allocator, owner: DaemonOwner) bool {
    const alive = platform.isAlive(owner.pid) catch return false;
    if (!alive) return true;
    const expected = owner.proc_start orelse return false;
    const actual = (platform.processStart(gpa, owner.pid) catch return false) orelse return false;
    defer gpa.free(actual);
    return !std.mem.eql(u8, expected, actual);
}

fn nowMs(io: std.Io) i64 {
    return std.Io.Clock.real.now(io).toMilliseconds();
}

/// 止めた結果。
const StopOutcome = union(enum) {
    not_running,
    stopped,
    /// 上限を過ぎても終わらなかった daemon の pid。
    stuck: i64,
};

/// 止める印を付けて、終わるのを待つ。DB がなければ作らずに not_running。
fn stopDaemon(init: std.process.Init) !StopOutcome {
    const io = init.io;
    const arena = init.arena.allocator();
    const data_dir = try paths.dataDir(arena, init.environ_map, builtin.os.tag);
    const db_path = try std.fmt.allocPrintSentinel(arena, "{s}{c}cc-ran.db", .{ data_dir, std.fs.path.sep }, 0);
    std.Io.Dir.cwd().access(io, db_path, .{}) catch return .not_running;

    // 待つ前に DB を閉じる（daemon の終了時の checkpoint の邪魔をしない）。
    const owner = blk: {
        var store = try Store.open(db_path, .read_write_create, busy_timeout_ms);
        defer store.close();
        try store.ensureSchema();
        break :blk try store.requestDaemonStop(arena, nowMs(io)) orelse return .not_running;
    };
    if (waitGone(io, init.gpa, owner, controlTimeoutMs(init.environ_map))) return .stopped;
    return .{ .stuck = owner.pid };
}

fn writeOut(init: std.process.Init, text: []const u8) void {
    platform.writeText(init.io, init.arena.allocator(), std.Io.File.stdout(), text) catch {};
}

fn writeErr(init: std.process.Init, text: []const u8) void {
    platform.writeText(init.io, init.arena.allocator(), std.Io.File.stderr(), text) catch {};
}

/// 「止まりません」を stderr に出す。
fn reportStuck(init: std.process.Init, pid: i64) void {
    const text = std.fmt.allocPrint(init.arena.allocator(), "daemon が止まりません（pid {d}）。\n", .{pid}) catch return;
    writeErr(init, text);
}

/// 思わぬエラー（DB が壊れているなど）を stderr に出す。
fn reportError(init: std.process.Init, what: []const u8, err: anyerror) void {
    const text = std.fmt.allocPrint(init.arena.allocator(), "{s}（{t}）。\n", .{ what, err }) catch return;
    writeErr(init, text);
}

/// `cc-ran daemon stop`。
/// - DB がなければ（作らずに）、または daemon が動いていなければ「daemon は動いていません。」で 0。
/// - 止める印を付け、元のプロセスが終わるまで待つ。終われば「daemon を止めました。」で 0。
/// - 上限を過ぎたら「daemon が止まりません（pid N）。」を stderr に出して 1。
pub fn stop(init: std.process.Init) u8 {
    const outcome = stopDaemon(init) catch |err| {
        reportError(init, "daemon を止められません", err);
        return 1;
    };
    switch (outcome) {
        .not_running => writeOut(init, "daemon は動いていません。\n"),
        .stopped => writeOut(init, "daemon を止めました。\n"),
        .stuck => |pid| {
            reportStuck(init, pid);
            return 1;
        },
    }
    return 0;
}

/// `cc-ran daemon restart`。止めてから、Hook と同じ方法で起動し、元と違う持ち主の heartbeat を待つ。
pub fn restart(init: std.process.Init) u8 {
    _ = init;
    @panic("TODO");
}
