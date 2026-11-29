//! platform.zig の macOS の実装。各関数の仕様は platform.zig のドキュメントコメントを参照。

const std = @import("std");

/// pid を OS の pid の型にする。0 以下と、型に収まらない pid は null（OS に問い合わせない）。
/// kill では 0 と負の pid がプロセスグループを指すので、ここで必ず除く。
fn toProcessId(pid: i64) ?std.c.pid_t {
    return if (pid <= 0) null else std.math.cast(std.c.pid_t, pid);
}

pub fn currentPid() !i64 {
    return std.c.getpid();
}

pub fn isAlive(pid: i64) !bool {
    const process_id = toProcessId(pid) orelse return false;
    // シグナル 0 は何も送らず、プロセスの存在と権限だけを確かめる。
    std.posix.kill(process_id, @fromBackingInt(0)) catch |err| switch (err) {
        error.ProcessNotFound => return false,
        // 権限がないだけなら、プロセスは存在する。
        error.PermissionDenied => return true,
        error.Unexpected => return err,
    };
    return true;
}

/// macOS の `procStart` の形式が未確認なので、常に null（spec §12-5）。
pub fn processStart(gpa: std.mem.Allocator, pid: i64) !?[]u8 {
    _ = gpa;
    _ = pid;
    return null;
}

pub fn spawnDetached(io: std.Io, gpa: std.mem.Allocator, argv: []const []const u8, cwd: []const u8) !void {
    _ = io;
    _ = gpa;
    _ = argv;
    _ = cwd;
    return error.NotImplemented;
}
