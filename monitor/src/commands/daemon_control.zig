//! `cc-ran daemon stop` と `cc-ran daemon restart`（設計メモ docs/specs/2026-12-31-cc-ran-daemon-control-design.md）。
//!
//! 止め方：store.requestDaemonStop で monitor_state の daemon_pid を消す（止める印）。daemon の次の heartbeat は
//! pid が合わずに失敗し、daemon は今ある終了処理（checkpoint → close）を通って自分で終わる。プロセスは殺さない。
//!
//! - 待つ上限は controlTimeoutMs（CC_RAN_DAEMON_CONTROL_TIMEOUT_MS、既定 10 秒）。
//! - 終了コードは 0 と 1 だけ。成功は stdout、失敗は stderr に、日本語の 1 行を出す。

const std = @import("std");
const builtin = @import("builtin");
const paths = @import("../paths.zig");
const platform = @import("../platform/platform.zig");
const store_mod = @import("../store.zig");

const Store = store_mod.Store;
const DaemonOwner = store_mod.DaemonOwner;

/// 待つ上限の既定値（設計メモの 10 秒）。
pub const default_timeout_ms: i64 = 10_000;

/// CC_RAN_DAEMON_CONTROL_TIMEOUT_MS。正の整数でなければ default_timeout_ms。テストで短くする。
pub fn controlTimeoutMs(env: *const std.process.Environ.Map) i64 {
    _ = env;
    @panic("TODO");
}

/// owner のプロセスが終わるか、開始時刻が owner.proc_start と違えば（pid の使い回し）true。上限を過ぎたら false。
pub fn waitGone(io: std.Io, gpa: std.mem.Allocator, owner: DaemonOwner, timeout_ms: i64) bool {
    _ = io;
    _ = gpa;
    _ = owner;
    _ = timeout_ms;
    @panic("TODO");
}

/// `cc-ran daemon stop`。
/// - DB がなければ（作らずに）、または daemon が動いていなければ「daemon は動いていません。」で 0。
/// - 止める印を付け、元のプロセスが終わるまで待つ。終われば「daemon を止めました。」で 0。
/// - 上限を過ぎたら「daemon が止まりません（pid N）。」を stderr に出して 1。
pub fn stop(init: std.process.Init) u8 {
    _ = init;
    @panic("TODO");
}

/// `cc-ran daemon restart`。止めてから、Hook と同じ方法で起動し、元と違う持ち主の heartbeat を待つ。
pub fn restart(init: std.process.Init) u8 {
    _ = init;
    @panic("TODO");
}
