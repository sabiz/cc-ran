//! config.json の読み直し（ConfigWatcher）のテスト。一時ディレクトリの実ファイルを使う。

const std = @import("std");
const cc_ran = @import("cc_ran");

const ConfigWatcher = cc_ran.config_watch.ConfigWatcher;
const io = std.testing.io;

const Dir = struct {
    tmp: std.testing.TmpDir,
    path: []u8,

    fn init() !Dir {
        var tmp = std.testing.tmpDir(.{});
        errdefer tmp.cleanup();
        const path = try std.fmt.allocPrint(std.testing.allocator, ".zig-cache/tmp/{s}/config.json", .{&tmp.sub_path});
        return .{ .tmp = tmp, .path = path };
    }

    fn deinit(self: *Dir) void {
        std.testing.allocator.free(self.path);
        self.tmp.cleanup();
    }

    fn write(self: *Dir, data: []const u8) !void {
        try self.tmp.dir.writeFile(io, .{ .sub_path = "config.json", .data = data });
    }

    fn remove(self: *Dir) !void {
        try self.tmp.dir.deleteFile(io, "config.json");
    }
};

test "config watch: it starts with the file's values" {
    var d = try Dir.init();
    defer d.deinit();
    try d.write("{\"endedGraceSeconds\": 60}");
    var w = try ConfigWatcher.init(std.testing.allocator, io, d.path);
    defer w.deinit();
    try std.testing.expectEqual(@as(i64, 60_000), w.config.ended_grace_ms);
}

test "config watch: it starts with defaults when the file is missing" {
    var d = try Dir.init();
    defer d.deinit();
    var w = try ConfigWatcher.init(std.testing.allocator, io, d.path);
    defer w.deinit();
    try std.testing.expectEqual(@as(i64, 300_000), w.config.ended_grace_ms);
    try std.testing.expect(!try w.refresh(io));
}

test "config watch: an unchanged file is not reloaded" {
    var d = try Dir.init();
    defer d.deinit();
    try d.write("{\"endedGraceSeconds\": 60}");
    var w = try ConfigWatcher.init(std.testing.allocator, io, d.path);
    defer w.deinit();
    try std.testing.expect(!try w.refresh(io));
    try std.testing.expectEqual(@as(i64, 60_000), w.config.ended_grace_ms);
}

test "config watch: an edit is noticed" {
    var d = try Dir.init();
    defer d.deinit();
    try d.write("{\"endedGraceSeconds\": 60}");
    var w = try ConfigWatcher.init(std.testing.allocator, io, d.path);
    defer w.deinit();
    try d.write("{\"endedGraceSeconds\": 120}");
    try std.testing.expect(try w.refresh(io));
    try std.testing.expectEqual(@as(i64, 120_000), w.config.ended_grace_ms);
}

test "config watch: a same-size edit is noticed" {
    var d = try Dir.init();
    defer d.deinit();
    try d.write("{\"endedGraceSeconds\": 60}");
    var w = try ConfigWatcher.init(std.testing.allocator, io, d.path);
    defer w.deinit();
    // 同じ長さで、すぐに書き直す（更新時刻が同じでも気づく）。
    try d.write("{\"endedGraceSeconds\": 90}");
    try std.testing.expect(try w.refresh(io));
    try std.testing.expectEqual(@as(i64, 90_000), w.config.ended_grace_ms);
}

test "config watch: a removed file goes back to defaults" {
    var d = try Dir.init();
    defer d.deinit();
    try d.write("{\"endedGraceSeconds\": 60}");
    var w = try ConfigWatcher.init(std.testing.allocator, io, d.path);
    defer w.deinit();
    try d.remove();
    try std.testing.expect(try w.refresh(io));
    try std.testing.expectEqual(@as(i64, 300_000), w.config.ended_grace_ms);
    try std.testing.expect(!try w.refresh(io));
}

test "config watch: broken JSON goes back to defaults" {
    var d = try Dir.init();
    defer d.deinit();
    try d.write("{\"endedGraceSeconds\": 60}");
    var w = try ConfigWatcher.init(std.testing.allocator, io, d.path);
    defer w.deinit();
    try d.write("{\"endedGraceSeconds\": ");
    try std.testing.expect(try w.refresh(io));
    try std.testing.expectEqual(@as(i64, 300_000), w.config.ended_grace_ms);
}

test "config watch: an unreadable file keeps the previous config" {
    var d = try Dir.init();
    defer d.deinit();
    try d.write("{\"endedGraceSeconds\": 60}");
    var w = try ConfigWatcher.init(std.testing.allocator, io, d.path);
    defer w.deinit();
    // 同じ名前のディレクトリにして、読めなくする。
    try d.remove();
    try d.tmp.dir.createDirPath(io, "config.json");
    try std.testing.expect(!try w.refresh(io));
    try std.testing.expectEqual(@as(i64, 60_000), w.config.ended_grace_ms);
}

test "config watch: models survive a reload and old generations are freed" {
    var d = try Dir.init();
    defer d.deinit();
    try d.write("{\"models\": {\"model-a\": 1000}}");
    // std.testing.allocator は、解放し忘れがあればテストを失敗にする。
    var w = try ConfigWatcher.init(std.testing.allocator, io, d.path);
    defer w.deinit();
    var i: usize = 1;
    while (i < 100) : (i += 1) {
        var buf: [64]u8 = undefined;
        const json = try std.fmt.bufPrint(&buf, "{{\"models\": {{\"model-a\": {d}}}}}", .{1000 + i});
        try d.write(json);
        try std.testing.expect(try w.refresh(io));
    }
    try std.testing.expectEqual(@as(?u64, 1099), w.config.modelOverride("model-a"));
}
