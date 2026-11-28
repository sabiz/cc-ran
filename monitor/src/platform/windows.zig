//! platform.zig の Windows の実装。各関数の仕様は platform.zig のドキュメントコメントを参照。

const std = @import("std");

pub fn currentPid() !i64 {
    return error.NotImplemented;
}

pub fn isAlive(pid: i64) !bool {
    _ = pid;
    return error.NotImplemented;
}

pub fn processStart(gpa: std.mem.Allocator, pid: i64) !?[]u8 {
    _ = gpa;
    _ = pid;
    return error.NotImplemented;
}

pub fn spawnDetached(io: std.Io, gpa: std.mem.Allocator, argv: []const []const u8, cwd: []const u8) !void {
    _ = io;
    _ = gpa;
    _ = argv;
    _ = cwd;
    return error.NotImplemented;
}
