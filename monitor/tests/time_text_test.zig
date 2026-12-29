const std = @import("std");
const cc_ran = @import("cc_ran");

const formatIso = cc_ran.time_text.formatIso;

/// UTC で 2027-01-15 08:00:00。
const t0: i64 = 1_800_000_000_000;
const hour: i32 = 3_600;

fn expectIso(expected: []const u8, ms: i64, offset_seconds: ?i32) !void {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    try std.testing.expectEqualStrings(expected, try formatIso(arena_state.allocator(), ms, offset_seconds));
}

test "time_text.formatIso: without an offset it is UTC with Z" {
    try expectIso("2027-01-15T08:00:00Z", t0, null);
    try expectIso("1970-01-01T00:00:00Z", 0, null);
}

test "time_text.formatIso: milliseconds are cut, not rounded" {
    try expectIso("2027-01-15T08:00:00Z", t0 + 999, null);
}

test "time_text.formatIso: a negative time counts as 0" {
    try expectIso("1970-01-01T00:00:00Z", -5_000, null);
}

test "time_text.formatIso: a positive offset moves the clock forward and is shown" {
    try expectIso("2027-01-15T17:00:00+09:00", t0, 9 * hour);
    try expectIso("2027-01-15T13:30:00+05:30", t0, 5 * hour + 30 * 60);
}

test "time_text.formatIso: a zero offset is shown as +00:00" {
    try expectIso("2027-01-15T08:00:00+00:00", t0, 0);
}

test "time_text.formatIso: a negative offset moves the clock back, across midnight" {
    try expectIso("2027-01-14T22:00:00-10:00", t0, -10 * hour);
    try expectIso("2027-01-15T04:30:00-03:30", t0, -(3 * hour + 30 * 60));
}

test "time_text.formatIso: a positive offset carries into the next day, month and year" {
    // UTC で 2026-12-31 20:00:00 は、+09:00 で 2027-01-01 05:00:00。
    try expectIso("2027-01-01T05:00:00+09:00", 1_798_747_200_000, 9 * hour);
}
