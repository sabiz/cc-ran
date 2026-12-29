//! 時刻を人が読む文字列にする（`cc-ran doctor` の表示）。

const std = @import("std");

/// epoch ミリ秒 ms を、秒までの ISO 8601 の文字列にする。
/// - offset_seconds が null なら UTC で、末尾は `Z`（例 `2027-01-15T08:00:00Z`）。
/// - そうでなければ、その時差を足した現地時刻で、末尾は `+09:00` の形の時差（例 `2027-01-15T17:00:00+09:00`）。
///   時差 0 は `+00:00`、負の時差は `-03:30` の形。
/// - 負の ms は 0（1970-01-01T00:00:00Z）とみなす。
pub fn formatIso(arena: std.mem.Allocator, ms: i64, offset_seconds: ?i32) ![]u8 {
    const utc_seconds = @divFloor(@max(ms, 0), 1000);
    const offset: i64 = offset_seconds orelse 0;
    const epoch_seconds: std.time.epoch.EpochSeconds = .{ .secs = @intCast(@max(utc_seconds + offset, 0)) };
    const year_day = epoch_seconds.getEpochDay().calculateYearDay();
    const month_day = year_day.calculateMonthDay();
    const day_seconds = epoch_seconds.getDaySeconds();
    const clock = try std.fmt.allocPrint(arena, "{d:0>4}-{d:0>2}-{d:0>2}T{d:0>2}:{d:0>2}:{d:0>2}", .{
        year_day.year,
        month_day.month.numeric(),
        month_day.day_index + 1,
        day_seconds.getHoursIntoDay(),
        day_seconds.getMinutesIntoHour(),
        day_seconds.getSecondsIntoMinute(),
    });
    if (offset_seconds == null) return std.fmt.allocPrint(arena, "{s}Z", .{clock});

    const sign: u8 = if (offset < 0) '-' else '+';
    const magnitude = @abs(offset);
    return std.fmt.allocPrint(arena, "{s}{c}{d:0>2}:{d:0>2}", .{ clock, sign, magnitude / 3600, magnitude % 3600 / 60 });
}
