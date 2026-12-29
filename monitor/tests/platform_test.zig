//! 実行中の OS で動かすテスト。Windows は手元と CI、macOS は CI で確かめる。

const std = @import("std");
const builtin = @import("builtin");
const cc_ran = @import("cc_ran");

const platform = cc_ran.platform;
const is_windows = builtin.os.tag == .windows;

/// Windows で、子プロセスのハンドルから pid を得る（std には宣言がない）。
extern "kernel32" fn GetProcessId(process: std.os.windows.HANDLE) callconv(.winapi) std.os.windows.DWORD;

/// OS から直接得た、このプロセスの pid（currentPid の答え合わせに使う）。
fn osPid() i64 {
    return if (is_windows) std.os.windows.GetCurrentProcessId() else std.c.getpid();
}

const WaitingChild = struct {
    child: std.process.Child,
    pid: i64,

    /// stdin を閉じて終わらせ、終了を待つ。wait の後は OS の資源も片付いている。
    fn finish(self: *WaitingChild) !void {
        const io = std.testing.io;
        if (self.child.stdin) |stdin| {
            stdin.close(io);
            self.child.stdin = null;
        }
        _ = try self.child.wait(io);
    }
};

/// stdin を閉じるまで終わらない子プロセスを起動する（sort は入力の終わりを待つ）。
fn spawnWaitingChild() !WaitingChild {
    const argv: []const []const u8 = if (is_windows) &.{"sort.exe"} else &.{"/usr/bin/sort"};
    const child = try std.process.spawn(std.testing.io, .{
        .argv = argv,
        .stdin = .pipe,
        .stdout = .ignore,
        .stderr = .ignore,
    });
    const pid: i64 = if (is_windows) GetProcessId(child.id.?) else child.id.?;
    return .{ .child = child, .pid = pid };
}

/// 子プロセスを起動して終了まで待ち、もう生きていない pid を返す。
fn deadPid() !i64 {
    var waiting = try spawnWaitingChild();
    try waiting.finish();
    return waiting.pid;
}

/// Windows で、ハンドルが終了を知らせるまで待つ（ハンドルは閉じない。std には宣言がない）。
extern "kernel32" fn WaitForSingleObject(handle: std.os.windows.HANDLE, milliseconds: std.os.windows.DWORD) callconv(.winapi) std.os.windows.DWORD;

/// Windows で、終了したがハンドルはまだ開いている子プロセスを作る。
/// wait を呼ぶまではプロセスのオブジェクトが残るので、pid を開けるが、もう動いていない。
fn exitedButOpenChild() !WaitingChild {
    var waiting = try spawnWaitingChild();
    errdefer waiting.finish() catch {};
    waiting.child.stdin.?.close(std.testing.io);
    waiting.child.stdin = null;
    const infinite: std.os.windows.DWORD = 0xFFFF_FFFF;
    _ = WaitForSingleObject(waiting.child.id.?, infinite);
    return waiting;
}

/// processStart を std.testing.allocator で呼ぶ。返った文字列は呼び出し側が解放する。
fn processStartOwned(pid: i64) !?[]u8 {
    return platform.processStart(std.testing.allocator, pid);
}

// ---------------------------------------------------------------------------
// currentPid と isAlive
// ---------------------------------------------------------------------------

test "platform.currentPid: matches the pid from the OS" {
    try std.testing.expectEqual(osPid(), try platform.currentPid());
}

test "platform.isAlive: our own process is alive" {
    try std.testing.expect(try platform.isAlive(try platform.currentPid()));
}

test "platform.isAlive: a running child is alive, and dead after it ends" {
    var waiting = try spawnWaitingChild();
    errdefer waiting.finish() catch {};
    try std.testing.expect(try platform.isAlive(waiting.pid));
    try waiting.finish();
    try std.testing.expect(!try platform.isAlive(waiting.pid));
}

test "platform.isAlive: on Windows, an exited process is dead even while its handle is open" {
    if (!is_windows) return error.SkipZigTest;
    var waiting = try exitedButOpenChild();
    defer waiting.finish() catch {};
    try std.testing.expect(!try platform.isAlive(waiting.pid));
}

test "platform.isAlive: zero and negative pids are dead" {
    // POSIX の kill では 0 と負の pid がプロセスグループを指すので、OS に渡す前に false にする。
    try std.testing.expect(!try platform.isAlive(0));
    try std.testing.expect(!try platform.isAlive(-1));
    try std.testing.expect(!try platform.isAlive(std.math.minInt(i64)));
}

test "platform.isAlive: unused and out-of-range pids are dead" {
    try std.testing.expect(!try platform.isAlive(2_000_000_000));
    // OS の pid の型（Windows は 32 ビット、macOS は符号付き 32 ビット）を超える値。
    try std.testing.expect(!try platform.isAlive(1 << 40));
    try std.testing.expect(!try platform.isAlive(std.math.maxInt(i64)));
}

test "platform.isAlive: a process we may not open is alive" {
    // Windows の pid 4 は System、macOS の pid 1 は launchd。一般ユーザーには開けない（権限がない）が、存在する。
    try std.testing.expect(try platform.isAlive(if (is_windows) 4 else 1));
}

// ---------------------------------------------------------------------------
// processStart
// ---------------------------------------------------------------------------

test "platform.processStart: on Windows, our start is the same twice and only digits" {
    if (!is_windows) return error.SkipZigTest;
    const first = (try processStartOwned(try platform.currentPid())) orelse return error.TestUnexpectedResult;
    defer std.testing.allocator.free(first);
    const second = (try processStartOwned(try platform.currentPid())) orelse return error.TestUnexpectedResult;
    defer std.testing.allocator.free(second);
    try std.testing.expectEqualStrings(first, second);
    try std.testing.expect(first.len > 0);
    for (first) |c| try std.testing.expect(std.ascii.isDigit(c));
}

test "platform.processStart: on Windows, our start is a FILETIME within the last hour" {
    if (!is_windows) return error.SkipZigTest;
    const text = (try processStartOwned(try platform.currentPid())) orelse return error.TestUnexpectedResult;
    defer std.testing.allocator.free(text);
    const start = try std.fmt.parseInt(u64, text, 10);
    // FILETIME は 1601-01-01 からの 100ns 単位。epoch との差は 116444736000000000。
    const now_ns = std.Io.Clock.real.now(std.testing.io).toNanoseconds();
    const now_filetime: u64 = @intCast(@divTrunc(now_ns, 100) + 116_444_736_000_000_000);
    const one_hour: u64 = 60 * 60 * 10_000_000;
    try std.testing.expect(start <= now_filetime);
    try std.testing.expect(start >= now_filetime - one_hour);
}

test "platform.processStart: on Windows, a child started later has a later start" {
    if (!is_windows) return error.SkipZigTest;
    const own_text = (try processStartOwned(try platform.currentPid())) orelse return error.TestUnexpectedResult;
    defer std.testing.allocator.free(own_text);

    var waiting = try spawnWaitingChild();
    defer waiting.finish() catch {};
    const child_text = (try processStartOwned(waiting.pid)) orelse return error.TestUnexpectedResult;
    defer std.testing.allocator.free(child_text);

    try std.testing.expect(try std.fmt.parseInt(u64, child_text, 10) > try std.fmt.parseInt(u64, own_text, 10));
}

test "platform.processStart: on macOS, it is null until the format is confirmed" {
    if (builtin.os.tag != .macos) return error.SkipZigTest;
    try std.testing.expectEqual(@as(?[]u8, null), try processStartOwned(try platform.currentPid()));
}

test "platform.processStart: a dead pid is null" {
    try std.testing.expectEqual(@as(?[]u8, null), try processStartOwned(try deadPid()));
}

test "platform.processStart: on Windows, an exited process is null even while its handle is open" {
    if (!is_windows) return error.SkipZigTest;
    var waiting = try exitedButOpenChild();
    defer waiting.finish() catch {};
    try std.testing.expectEqual(@as(?[]u8, null), try processStartOwned(waiting.pid));
}

test "platform.processStart: zero, negative and out-of-range pids are null" {
    try std.testing.expectEqual(@as(?[]u8, null), try processStartOwned(0));
    try std.testing.expectEqual(@as(?[]u8, null), try processStartOwned(-1));
    try std.testing.expectEqual(@as(?[]u8, null), try processStartOwned(1 << 40));
}

comptime {
    std.testing.refAllDecls(platform);
}

// ---------------------------------------------------------------------------
// utcOffsetSeconds
// ---------------------------------------------------------------------------

extern "kernel32" fn GetSystemTimeAsFileTime(file_time: *std.os.windows.FILETIME) callconv(.winapi) void;
extern "kernel32" fn FileTimeToLocalFileTime(file_time: *const std.os.windows.FILETIME, local_file_time: *std.os.windows.FILETIME) callconv(.winapi) std.os.windows.BOOL;

fn fileTimeValue(file_time: std.os.windows.FILETIME) i64 {
    return @intCast((@as(u64, file_time.dwHighDateTime) << 32) | file_time.dwLowDateTime);
}

/// 1601-01-01 から 1970-01-01 までの 100ns の数。
const filetime_unix_epoch: i64 = 116_444_736_000_000_000;

test "platform.utcOffsetSeconds: now gives an offset within 14 hours, in 15 minute steps" {
    const offset = platform.utcOffsetSeconds(std.Io.Clock.real.now(std.testing.io).toMilliseconds()) orelse return error.TestUnexpectedResult;
    try std.testing.expect(offset >= -14 * 3_600 and offset <= 14 * 3_600);
    try std.testing.expectEqual(@as(i32, 0), @rem(offset, 15 * 60));
}

test "platform.utcOffsetSeconds: on Windows, now matches FileTimeToLocalFileTime" {
    if (!is_windows) return error.SkipZigTest;
    var utc: std.os.windows.FILETIME = undefined;
    GetSystemTimeAsFileTime(&utc);
    var local: std.os.windows.FILETIME = undefined;
    if (FileTimeToLocalFileTime(&utc, &local) == .FALSE) return error.TestUnexpectedResult;
    const expected: i32 = @intCast(@divTrunc(fileTimeValue(local) - fileTimeValue(utc), 10_000_000));
    const ms = @divTrunc(fileTimeValue(utc) - filetime_unix_epoch, 10_000);
    try std.testing.expectEqual(@as(?i32, expected), platform.utcOffsetSeconds(ms));
}
