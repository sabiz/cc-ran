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

const StartupInfoW = extern struct {
    cb: u32 = @sizeOf(StartupInfoW),
    reserved: ?[*:0]u16 = null,
    desktop: ?[*:0]u16 = null,
    title: ?[*:0]u16 = null,
    x: u32 = 0,
    y: u32 = 0,
    x_size: u32 = 0,
    y_size: u32 = 0,
    x_count_chars: u32 = 0,
    y_count_chars: u32 = 0,
    fill: u32 = 0,
    flags: u32 = 0,
    show_window: u16 = 0,
    reserved2_size: u16 = 0,
    reserved2: ?*u8 = null,
    std_input: ?*anyopaque = null,
    std_output: ?*anyopaque = null,
    std_error: ?*anyopaque = null,
};
const ProcessInformation = extern struct {
    process: ?std.os.windows.HANDLE = null,
    thread: ?std.os.windows.HANDLE = null,
    process_id: u32 = 0,
    thread_id: u32 = 0,
};
// 切り離して起動するための CreateProcessW と、その引数の構造体。
extern "kernel32" fn CreateProcessW(app: ?[*:0]const u16, cmd: ?[*:0]u16, pa: ?*anyopaque, ta: ?*anyopaque, inherit: std.os.windows.BOOL, flags: u32, env: ?*anyopaque, dir: ?[*:0]const u16, si: *StartupInfoW, pi: *ProcessInformation) callconv(.winapi) std.os.windows.BOOL;

const DETACHED_PROCESS: u32 = 0x00000008;
const CREATE_NEW_PROCESS_GROUP: u32 = 0x00000200;
const CREATE_NO_WINDOW: u32 = 0x08000000;

/// argv を、CommandLineToArgvW の規則で 1 本のコマンドラインにする。
fn appendQuoted(list: *std.ArrayList(u8), gpa: std.mem.Allocator, arg: []const u8) !void {
    try list.append(gpa, '"');
    var backslashes: usize = 0;
    for (arg) |ch| {
        if (ch == '\\') {
            backslashes += 1;
            continue;
        }
        if (ch == '"') {
            try list.appendNTimes(gpa, '\\', backslashes * 2 + 1);
        } else {
            try list.appendNTimes(gpa, '\\', backslashes);
        }
        backslashes = 0;
        try list.append(gpa, ch);
    }
    try list.appendNTimes(gpa, '\\', backslashes * 2);
    try list.append(gpa, '"');
}

pub fn spawnDetached(io: std.Io, gpa: std.mem.Allocator, argv: []const []const u8, cwd: []const u8) !void {
    _ = io;
    var line: std.ArrayList(u8) = .empty;
    defer line.deinit(gpa);
    for (argv, 0..) |arg, i| {
        if (i > 0) try line.append(gpa, ' ');
        try appendQuoted(&line, gpa, arg);
    }
    const app_w = try std.unicode.wtf8ToWtf16LeAllocZ(gpa, argv[0]);
    defer gpa.free(app_w);
    const line_w = try std.unicode.wtf8ToWtf16LeAllocZ(gpa, line.items);
    defer gpa.free(line_w);
    const cwd_w = try std.unicode.wtf8ToWtf16LeAllocZ(gpa, cwd);
    defer gpa.free(cwd_w);

    // ハンドルを引き継がない（bInheritHandles = FALSE）。Hook の stdout のパイプを daemon に持たせないため。
    // 環境変数は親から引き継ぐ（env = null）。
    var startup: StartupInfoW = .{};
    var info: ProcessInformation = .{};
    const flags = DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP | CREATE_NO_WINDOW;
    if (CreateProcessW(app_w.ptr, line_w.ptr, null, null, .FALSE, flags, null, cwd_w.ptr, &startup, &info) == .FALSE) {
        return error.SpawnFailed;
    }
    if (info.thread) |handle| std.os.windows.CloseHandle(handle);
    if (info.process) |handle| std.os.windows.CloseHandle(handle);
}

// コンソールに UTF-16 で書くための API（writeText）。
extern "kernel32" fn GetConsoleMode(console: std.os.windows.HANDLE, mode: *std.os.windows.DWORD) callconv(.winapi) std.os.windows.BOOL;
extern "kernel32" fn WriteConsoleW(console: std.os.windows.HANDLE, buffer: [*]const u16, length: std.os.windows.DWORD, written: ?*std.os.windows.DWORD, reserved: ?*anyopaque) callconv(.winapi) std.os.windows.BOOL;

pub fn writeText(io: std.Io, gpa: std.mem.Allocator, file: std.Io.File, text: []const u8) !void {
    // GetConsoleMode が失敗するなら、コンソールではない（パイプやファイル）。
    var mode: std.os.windows.DWORD = 0;
    if (GetConsoleMode(file.handle, &mode) == .FALSE) return file.writeStreamingAll(io, text);
    const wide = std.unicode.wtf8ToWtf16LeAlloc(gpa, text) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        // UTF-8 として正しくない文字列は、変換せずにそのまま書く。
        error.InvalidWtf8 => return file.writeStreamingAll(io, text),
    };
    defer gpa.free(wide);
    var rest: []const u16 = wide;
    while (rest.len > 0) {
        const length: std.os.windows.DWORD = @intCast(@min(rest.len, 8192));
        var written: std.os.windows.DWORD = 0;
        if (WriteConsoleW(file.handle, rest.ptr, length, &written, null) == .FALSE or written == 0) return error.WriteFailed;
        rest = rest[written..];
    }
}

const SystemTime = extern struct {
    year: u16,
    month: u16,
    day_of_week: u16,
    day: u16,
    hour: u16,
    minute: u16,
    second: u16,
    milliseconds: u16,
};

extern "kernel32" fn SystemTimeToTzSpecificLocalTime(time_zone: ?*const anyopaque, universal_time: *const SystemTime, local_time: *SystemTime) callconv(.winapi) std.os.windows.BOOL;

/// 1970-01-01 からの日数（グレゴリオ暦。month は 1〜12）。
fn daysFromCivil(year: i64, month: i64, day: i64) i64 {
    const y = if (month <= 2) year - 1 else year;
    const era = @divFloor(y, 400);
    const year_of_era = y - era * 400;
    const day_of_year = @divFloor(153 * @mod(month + 9, 12) + 2, 5) + day - 1;
    const day_of_era = year_of_era * 365 + @divFloor(year_of_era, 4) - @divFloor(year_of_era, 100) + day_of_year;
    return era * 146_097 + day_of_era - 719_468;
}

fn epochSecondsOf(time: SystemTime) i64 {
    const days = daysFromCivil(time.year, time.month, time.day);
    return days * 86_400 + @as(i64, time.hour) * 3_600 + @as(i64, time.minute) * 60 + time.second;
}

pub fn utcOffsetSeconds(ms: i64) ?i32 {
    if (ms < 0) return null;
    const utc_seconds = @divFloor(ms, 1000);
    const epoch_seconds: std.time.epoch.EpochSeconds = .{ .secs = @intCast(utc_seconds) };
    const year_day = epoch_seconds.getEpochDay().calculateYearDay();
    const month_day = year_day.calculateMonthDay();
    const day_seconds = epoch_seconds.getDaySeconds();
    const utc: SystemTime = .{
        .year = year_day.year,
        .month = month_day.month.numeric(),
        .day_of_week = 0, // 入力では使われない
        .day = month_day.day_index + 1,
        .hour = day_seconds.getHoursIntoDay(),
        .minute = day_seconds.getMinutesIntoHour(),
        .second = day_seconds.getSecondsIntoMinute(),
        .milliseconds = 0,
    };
    var local: SystemTime = undefined;
    // null：システムに設定されたタイムゾーン（その時点の夏時間も反映される）。
    if (SystemTimeToTzSpecificLocalTime(null, &utc, &local) == .FALSE) return null;
    return std.math.cast(i32, epochSecondsOf(local) - utc_seconds);
}
