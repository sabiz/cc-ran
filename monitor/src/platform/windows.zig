//! platform.zig の Windows の実装。各関数の仕様は platform.zig のドキュメントコメントを参照。

const std = @import("std");
extern "kernel32" fn OpenProcess(desired_access: std.os.windows.DWORD, inherit_handle: std.os.windows.BOOL, process_id: std.os.windows.DWORD) callconv(.winapi) ?std.os.windows.HANDLE;
extern "kernel32" fn GetExitCodeProcess(process: std.os.windows.HANDLE, exit_code: *std.os.windows.DWORD) callconv(.winapi) std.os.windows.BOOL;
extern "kernel32" fn GetProcessTimes(process: std.os.windows.HANDLE, creation_time: *std.os.windows.FILETIME, exit_time: *std.os.windows.FILETIME, kernel_time: *std.os.windows.FILETIME, user_time: *std.os.windows.FILETIME) callconv(.winapi) std.os.windows.BOOL;

const PROCESS_QUERY_LIMITED_INFORMATION: std.os.windows.DWORD = 0x1000;
const STILL_ACTIVE: std.os.windows.DWORD = 259;

/// pid を OS の pid の型にする。0 以下と、型に収まらない pid は null（OS に問い合わせない）。
fn toProcessId(pid: i64) ?std.os.windows.DWORD {
    return if (pid <= 0) null else std.math.cast(std.os.windows.DWORD, pid);
}

/// 情報の問い合わせ用にプロセスを開く。失敗したら null で、理由は直後の GetLastError で分かる。
/// 開いたハンドルは呼び出し側が CloseHandle で閉じる。
fn openForQuery(process_id: std.os.windows.DWORD) ?std.os.windows.HANDLE {
    return OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, .FALSE, process_id);
}

pub fn currentPid() !i64 {
    return std.os.windows.GetCurrentProcessId();
}

pub fn isAlive(pid: i64) !bool {
    const process_id = toProcessId(pid) orelse return false;
    if (openForQuery(process_id)) |handle| {
        defer std.os.windows.CloseHandle(handle);
        var exit_code: std.os.windows.DWORD = 0;
        const result = GetExitCodeProcess(handle, &exit_code);
        return result == .FALSE or exit_code == STILL_ACTIVE;
    } else {
        // 開けなくても、権限がないだけならプロセスは存在する。
        const last_error = std.os.windows.GetLastError();
        return last_error == .ACCESS_DENIED;
    }
}

pub fn processStart(gpa: std.mem.Allocator, pid: i64) !?[]u8 {
    const process_id = toProcessId(pid) orelse return null;
    const handle = openForQuery(process_id) orelse return null;
    defer std.os.windows.CloseHandle(handle);
    // 終了したプロセスも、誰かがハンドルを持っている間は開けるので、まだ動いているかを確かめる。
    var exit_code: std.os.windows.DWORD = 0;
    if (GetExitCodeProcess(handle, &exit_code) == .FALSE or exit_code != STILL_ACTIVE) {
        return null;
    }
    var creation_time: std.os.windows.FILETIME = undefined;
    var exit_time: std.os.windows.FILETIME = undefined;
    var kernel_time: std.os.windows.FILETIME = undefined;
    var user_time: std.os.windows.FILETIME = undefined;
    if (GetProcessTimes(handle, &creation_time, &exit_time, &kernel_time, &user_time) == .FALSE) {
        return null;
    }
    const result_time = (@as(u64, creation_time.dwHighDateTime) << 32) | creation_time.dwLowDateTime;
    return try std.fmt.allocPrint(gpa, "{d}", .{result_time});
}

pub fn spawnDetached(io: std.Io, gpa: std.mem.Allocator, argv: []const []const u8, cwd: []const u8) !void {
    _ = io;
    _ = gpa;
    _ = argv;
    _ = cwd;
    return error.NotImplemented;
}
