//! config.json の読み直し（設計メモ docs/specs/2026-12-31-cc-ran-daemon-control-design.md「設定の読み直し」）。
//!
//! - daemon は tick の前に毎回 refresh を呼ぶ。中身が前回と違えば読み直す。
//! - 変更の見分け方は、中身のハッシュ（Wyhash）。更新時刻の粒度に頼らない。読む上限は 1 MiB。
//! - ファイルがない → 既定値。読めない JSON と範囲の外の値 → config.parse のとおり（既定値）。
//! - ファイルはあるが読めない（FileNotFound 以外のエラー。保存の途中など）→ 前の設定のまま。
//! - 設定のメモリは世代ごとの arena に置き、入れ替えたら古い arena を解放する（daemon は何日も動くため）。

const std = @import("std");
const config_mod = @import("../config.zig");

/// config.json を読む上限。
pub const max_config_bytes: usize = 1024 * 1024;

pub const ConfigWatcher = struct {
    /// 今の設定。refresh で入れ替わる（ポインタは変わらないので、tick.Context に &watcher.config を渡せる）。
    config: config_mod.Config = .{},
    gpa: std.mem.Allocator,
    path: []const u8,
    arena: std.heap.ArenaAllocator,
    /// 前回読んだ中身のハッシュ。ファイルがなかったときは null。
    hash: ?u64 = null,

    /// path を読んで始める（ない、読めないなら既定値）。path は複製して持つ。
    pub fn init(gpa: std.mem.Allocator, io: std.Io, path: []const u8) !ConfigWatcher {
        var self: ConfigWatcher = .{
            .gpa = gpa,
            .path = try gpa.dupe(u8, path),
            .arena = std.heap.ArenaAllocator.init(gpa),
        };
        errdefer self.deinit();
        _ = try self.refresh(io);
        return self;
    }

    /// 中身が前回と違えば読み直して true。同じなら false。
    pub fn refresh(self: *ConfigWatcher, io: std.Io) !bool {
        const bytes = std.Io.Dir.cwd().readFileAlloc(io, self.path, self.gpa, .limited(max_config_bytes)) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.FileNotFound => {
                if (self.hash == null) return false;
                self.replace(std.heap.ArenaAllocator.init(self.gpa), .{}, null);
                return true;
            },
            // 保存の途中などで一時的に読めないだけかもしれないので、前の設定を使い続ける。
            else => return false,
        };
        defer self.gpa.free(bytes);

        const hash = std.hash.Wyhash.hash(0, bytes);
        if (self.hash) |previous| {
            if (previous == hash) return false;
        }
        var next = std.heap.ArenaAllocator.init(self.gpa);
        errdefer next.deinit();
        const config = try config_mod.parse(next.allocator(), bytes);
        self.replace(next, config, hash);
        return true;
    }

    /// 新しい世代に入れ替え、古い arena を解放する。
    fn replace(self: *ConfigWatcher, arena: std.heap.ArenaAllocator, config: config_mod.Config, hash: ?u64) void {
        self.arena.deinit();
        self.arena = arena;
        self.config = config;
        self.hash = hash;
    }

    pub fn deinit(self: *ConfigWatcher) void {
        self.arena.deinit();
        self.gpa.free(self.path);
    }
};
