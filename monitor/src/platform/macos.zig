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
    // fork の後はメモリを確保しないので、必要なものは先に作る。
    const argv_z = try gpa.allocSentinel(?[*:0]const u8, argv.len, null);
    defer gpa.free(argv_z);
    var owned: usize = 0;
    defer for (argv_z[0..owned]) |arg| gpa.free(std.mem.span(arg.?));
    for (argv, 0..) |arg, i| {
        argv_z[i] = try gpa.dupeSentinel(u8, arg, 0);
        owned += 1;
    }
    const cwd_z = try gpa.dupeSentinel(u8, cwd, 0);
    defer gpa.free(cwd_z);

    const pid = std.c.fork();
    if (pid < 0) return error.SpawnFailed;
    if (pid > 0) return;

    // 子：新しいセッションにして、Hook の stdio を手放し、作業ディレクトリを移ってから起動し直す。
    _ = std.c.setsid();
    const null_fd = std.c.open("/dev/null", .{ .ACCMODE = .RDWR });
    if (null_fd >= 0) {
        _ = std.c.dup2(null_fd, 0);
        _ = std.c.dup2(null_fd, 1);
        _ = std.c.dup2(null_fd, 2);
    }
    _ = std.c.chdir(cwd_z.ptr);
    _ = std.c.execve(argv_z[0].?, argv_z.ptr, @ptrCast(std.c.environ));
    std.c._exit(127);
}

pub fn writeText(io: std.Io, gpa: std.mem.Allocator, file: std.Io.File, text: []const u8) !void {
    _ = io;
    _ = gpa;
    _ = file;
    _ = text;
    return error.NotImplemented;
}
