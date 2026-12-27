//! `cc-ran <サブコマンド>` の振り分け（spec §1.2）。
//!
//! - `hook` → commands/hook.zig の run。
//! - `daemon` → commands/daemon.zig の run。
//! - `status` → commands/status.zig の run。`doctor` → commands/doctor.zig の run。
//! - 引数なしと不明なサブコマンドは、使い方を stderr に出して 1 を返す。使い方には 4 つのサブコマンドをすべて載せる。
//!   2 は使わない（Hook の exit 2 は Claude Code をブロックするため）。

const std = @import("std");
const hook = @import("commands/hook.zig");
const daemon = @import("commands/daemon.zig");
const status = @import("commands/status.zig");
const doctor = @import("commands/doctor.zig");

const usage = "usage: cc-ran <hook|daemon|status|doctor>\n";

/// プロセスの終了コードを返す。
pub fn run(init: std.process.Init) u8 {
    const args = init.minimal.args.toSlice(init.arena.allocator()) catch return 1;
    if (args.len >= 2) {
        if (std.mem.eql(u8, args[1], "hook")) return hook.run(init);
        if (std.mem.eql(u8, args[1], "daemon")) return daemon.run(init);
        if (std.mem.eql(u8, args[1], "status")) return status.run(init);
        if (std.mem.eql(u8, args[1], "doctor")) return doctor.run(init);
    }
    std.Io.File.stderr().writeStreamingAll(init.io, usage) catch {};
    return 1;
}
