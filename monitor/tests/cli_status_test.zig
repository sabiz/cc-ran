//! `cc-ran status`、`cc-ran doctor`、使い方の表示のテスト。ビルドした本物の cc-ran を実行する（cli_support.zig）。
//! Fixture の既定では DB があり、heartbeat が 1 時間先なので daemon_alive = 1、hooks_seen = 0。

const std = @import("std");
const builtin = @import("builtin");
const cc_ran = @import("cc_ran");
const cli = @import("cli_support.zig");

const Fixture = cli.Fixture;
const Store = cc_ran.store.Store;
const SessionRow = cc_ran.store.SessionRow;
const io = cli.io;

const exe_name = if (builtin.os.tag == .windows) "cc-ran.exe" else "cc-ran";
const path_separator = if (builtin.os.tag == .windows) ";" else ":";
/// 1_800_000_000_000 ms（UTC で 2027-01-15 08:00:00）
const last_hook_ms: i64 = 1_800_000_000_000;
/// SQLite のヘッダーで始まらないので、開くと SQLITE_NOTADB になる。
const not_a_database = "this is not a database, just some bytes that do not start with the SQLite header.\n";

fn expectContains(haystack: []const u8, needle: []const u8) !void {
    if (std.mem.indexOf(u8, haystack, needle) == null) {
        std.debug.print("\n--- expected to find ---\n{s}\n--- in ---\n{s}\n", .{ needle, haystack });
        return error.TestExpectedContains;
    }
}

fn expectNotContains(haystack: []const u8, needle: []const u8) !void {
    if (std.mem.indexOf(u8, haystack, needle) != null) {
        std.debug.print("\n--- expected NOT to find ---\n{s}\n--- in ---\n{s}\n", .{ needle, haystack });
        return error.TestUnexpectedContains;
    }
}

/// 空でない行。
fn lines(arena: std.mem.Allocator, text: []const u8) ![]const []const u8 {
    var list: std.ArrayList([]const u8) = .empty;
    var it = std.mem.splitScalar(u8, text, '\n');
    while (it.next()) |line| {
        if (line.len > 0) try list.append(arena, line);
    }
    return list.items;
}

/// status の 1 行（commands/status.zig の形）。
fn statusLine(arena: std.mem.Allocator, attention: []const u8, context: []const u8, estimated: bool, name: []const u8) ![]const u8 {
    return std.fmt.allocPrint(arena, "{s:<16} {s:>4}{s}  {s}", .{ attention, context, if (estimated) " 推定" else "     ", name });
}

fn session(session_id: []const u8, display_name: []const u8, sort_rank: i64, attention: cc_ran.model.Attention) SessionRow {
    return .{
        .session_id = session_id,
        .display_name = display_name,
        .attention = attention,
        .attention_since = 1_000,
        .last_activity_at = 1_000,
        .sort_rank = sort_rank,
    };
}

fn putSessions(f: *Fixture, rows: []const SessionRow) !void {
    var store = try Store.open(f.db_path, .read_write_create, 1_000);
    defer store.close();
    for (rows) |row| try store.upsertSession(row);
}

fn sql(f: *Fixture, text: [:0]const u8) !void {
    var conn = try f.raw();
    defer conn.close();
    try conn.mustExec(text);
}

fn dirExists(f: *Fixture, sub_path: []const u8) bool {
    f.tmp.dir.access(io, sub_path, .{}) catch return false;
    return true;
}

/// 一時ディレクトリの中に、cc-ran という名前の空のファイルを置いたディレクトリを作る。
fn fakeBin(f: *Fixture, sub_dir: []const u8) !struct { dir: []const u8, exe: []const u8 } {
    try f.tmp.dir.createDirPath(io, sub_dir);
    const file_sub = try std.fs.path.join(f.arena(), &.{ sub_dir, exe_name });
    try f.tmp.dir.writeFile(io, .{ .sub_path = file_sub, .data = "" });
    const dir = try f.path(sub_dir);
    return .{ .dir = dir, .exe = try std.fs.path.join(f.arena(), &.{ dir, exe_name }) };
}

fn emptyDir(f: *Fixture, sub_dir: []const u8) ![]const u8 {
    try f.tmp.dir.createDirPath(io, sub_dir);
    return f.path(sub_dir);
}

/// 読み取り専用にした permissions。Windows の Permissions.setReadOnly は std 0.17.1 で
/// FILE_ATTRIBUTE_READONLY を参照してコンパイルできないので、属性のビット（0x1）を直接立てる。
fn readOnly(permissions: std.Io.File.Permissions) std.Io.File.Permissions {
    if (builtin.os.tag != .windows) return permissions.setReadOnly(true);
    const file_attribute_readonly: u32 = 0x1;
    return @fromBackingInt(@backingInt(permissions) | file_attribute_readonly);
}

fn readDb(f: *Fixture) ![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(io, f.db_path, f.arena(), .limited(64 * 1024 * 1024));
}

// ---------------------------------------------------------------------------
// status
// ---------------------------------------------------------------------------

test "cli status: sessions come in sort_rank order with attention, context percent and name" {
    const f = try Fixture.init(.{});
    defer f.deinit();
    var gamma = session("s-g", "gamma", 2, .idle);
    gamma.context_window_tokens = 200_000;
    var alpha = session("s-z", "alpha", 0, .needs_permission); // ID の順とは逆
    alpha.context_used_tokens = 84_000;
    alpha.context_window_tokens = 200_000;
    alpha.window_source = .builtin;
    var beta = session("s-b", "beta", 1, .working);
    beta.context_used_tokens = 50_000;
    beta.context_window_tokens = 200_000;
    beta.window_source = .config;
    try putSessions(f, &.{ gamma, alpha, beta });

    const r = try f.runCli(&.{"status"}, null);
    try std.testing.expectEqual(@as(?u8, 0), r.exit_code);
    try std.testing.expectEqualStrings("", r.stderr);
    const a = f.arena();
    const got = try lines(a, r.stdout);
    try std.testing.expectEqual(@as(usize, 3), got.len);
    try std.testing.expectEqualStrings(try statusLine(a, "needs_permission", "42%", false, "alpha"), got[0]);
    try std.testing.expectEqualStrings(try statusLine(a, "working", "25%", false, "beta"), got[1]);
    try std.testing.expectEqualStrings(try statusLine(a, "idle", "-", false, "gamma"), got[2]);
    try expectNotContains(r.stdout, "推定");
}

test "cli status: a fallback window is marked 推定, and percents are rounded" {
    const f = try Fixture.init(.{});
    defer f.deinit();
    var guessed = session("s-1", "guessed", 0, .working);
    guessed.context_used_tokens = 85_200; // 42.6% → 43%
    guessed.context_window_tokens = 200_000;
    guessed.window_source = .fallback;
    var over = session("s-2", "over", 1, .done);
    over.context_used_tokens = 210_000; // 105%
    over.context_window_tokens = 200_000;
    over.window_source = .observed;
    try putSessions(f, &.{ guessed, over });

    const r = try f.runCli(&.{"status"}, null);
    try std.testing.expectEqual(@as(?u8, 0), r.exit_code);
    const a = f.arena();
    const got = try lines(a, r.stdout);
    try std.testing.expectEqual(@as(usize, 2), got.len);
    try std.testing.expectEqualStrings(try statusLine(a, "working", "43%", true, "guessed"), got[0]);
    try std.testing.expectEqualStrings(try statusLine(a, "done", "105%", false, "over"), got[1]);
}

test "cli status: Japanese names come out as UTF-8 bytes unchanged" {
    const f = try Fixture.init(.{});
    defer f.deinit();
    try putSessions(f, &.{session("s-1", "データ移行 テスト🚀", 0, .needs_input)});

    const r = try f.runCli(&.{"status"}, null);
    try std.testing.expectEqual(@as(?u8, 0), r.exit_code);
    const got = try lines(f.arena(), r.stdout);
    try std.testing.expectEqual(@as(usize, 1), got.len);
    try std.testing.expectEqualStrings(try statusLine(f.arena(), "needs_input", "-", false, "データ移行 テスト🚀"), got[0]);
}

test "cli status: no sessions prints セッションなし" {
    const f = try Fixture.init(.{});
    defer f.deinit();
    const r = try f.runCli(&.{"status"}, null);
    try std.testing.expectEqual(@as(?u8, 0), r.exit_code);
    try std.testing.expectEqualStrings("セッションなし\n", r.stdout);
}

/// daemon が止まっているときに status の最後に出す行（spec §1.4）。
const daemon_stopped_hint = "daemon: 停止中（表示は daemon が最後に処理した時点のものです。次の Hook で起動します）";

test "cli status: a stopped daemon is pointed out after the sessions" {
    const f = try Fixture.init(.{});
    defer f.deinit();
    try putSessions(f, &.{session("s-a", "alpha", 0, .working)});
    try sql(f, "UPDATE monitor_state SET daemon_heartbeat_at = 1000");

    const r = try f.runCli(&.{"status"}, null);
    try std.testing.expectEqual(@as(?u8, 0), r.exit_code);
    const a = f.arena();
    const got = try lines(a, r.stdout);
    try std.testing.expectEqual(@as(usize, 2), got.len);
    try std.testing.expectEqualStrings(try statusLine(a, "working", "-", false, "alpha"), got[0]);
    try std.testing.expectEqualStrings(daemon_stopped_hint, got[1]);
}

test "cli status: a daemon that never ran is pointed out even with no sessions" {
    const f = try Fixture.init(.{});
    defer f.deinit();
    try sql(f, "UPDATE monitor_state SET daemon_heartbeat_at = NULL");
    const r = try f.runCli(&.{"status"}, null);
    try std.testing.expectEqual(@as(?u8, 0), r.exit_code);
    try std.testing.expectEqualStrings("セッションなし\n" ++ daemon_stopped_hint ++ "\n", r.stdout);
}

test "cli status: a running daemon adds no line" {
    const f = try Fixture.init(.{});
    defer f.deinit();
    try putSessions(f, &.{session("s-a", "alpha", 0, .working)});
    const r = try f.runCli(&.{"status"}, null);
    try std.testing.expectEqual(@as(usize, 1), (try lines(f.arena(), r.stdout)).len);
    try expectNotContains(r.stdout, "daemon");
}

test "cli status: without a database it says データなし, exits 0 and creates nothing" {
    const f = try Fixture.init(.{ .suppress_daemon = false });
    defer f.deinit();
    const r = try f.runCli(&.{"status"}, null);
    try std.testing.expectEqual(@as(?u8, 0), r.exit_code);
    try std.testing.expect(std.mem.startsWith(u8, r.stdout, "データなし"));
    try std.testing.expect(!f.dbExists());
    try std.testing.expect(!dirExists(f, "home"));
}

test "cli status: an unreadable database exits 1 with the reason on stderr" {
    const f = try Fixture.init(.{ .suppress_daemon = false });
    defer f.deinit();
    try f.tmp.dir.createDirPath(io, "home");
    try f.tmp.dir.writeFile(io, .{ .sub_path = "home/cc-ran.db", .data = not_a_database });

    const r = try f.runCli(&.{"status"}, null);
    try std.testing.expectEqual(@as(?u8, 1), r.exit_code);
    try std.testing.expectEqualStrings("", r.stdout);
    try std.testing.expect(r.stderr.len > 0);
}

// ---------------------------------------------------------------------------
// doctor
// ---------------------------------------------------------------------------

test "cli doctor: a healthy setup shows the data dir, a writable DB, the daemon, the last hook and cc-ran on PATH" {
    const f = try Fixture.init(.{});
    defer f.deinit();
    try sql(f, "UPDATE monitor_state SET hooks_seen = 1, last_hook_at = 1800000000000");
    const empty = try emptyDir(f, "empty");
    const bin = try fakeBin(f, "bin");
    // 最初のディレクトリにはなく、2 つ目にある。
    var env = try f.envWith("PATH", try std.mem.concat(f.arena(), u8, &.{ empty, path_separator, bin.dir }));
    defer env.deinit();

    const r = try f.runCli(&.{"doctor"}, &env);
    try std.testing.expectEqual(@as(?u8, 0), r.exit_code);
    try std.testing.expectEqualStrings("", r.stderr);
    const a = f.arena();
    try expectContains(r.stdout, try std.fmt.allocPrint(a, "データディレクトリ: {s}\n", .{f.home}));
    try expectContains(r.stdout, try std.fmt.allocPrint(a, "DB: {s}（書き込み可）\n", .{f.db_path}));
    try expectContains(r.stdout, "daemon: 動作中\n");
    // 現地時刻で、時差つき（spec §1.4）。CI の UTC の PC では +00:00 になる。
    const shown = try cc_ran.time_text.formatIso(a, last_hook_ms, cc_ran.platform.utcOffsetSeconds(last_hook_ms));
    try expectContains(r.stdout, try std.fmt.allocPrint(a, "Hook の受信: あり（最後: {s}）\n", .{shown}));
    try expectNotContains(r.stdout, "Z）");
    try expectContains(r.stdout, try std.fmt.allocPrint(a, "PATH: {s}\n", .{bin.exe}));
    try expectNotContains(r.stdout, "/plugin install");
    try expectNotContains(r.stdout, "見つかりません");
}

test "cli doctor: cc-ran missing from PATH is pointed out with where to put it" {
    const f = try Fixture.init(.{});
    defer f.deinit();
    var env = try f.envWith("PATH", try emptyDir(f, "empty"));
    defer env.deinit();

    const r = try f.runCli(&.{"doctor"}, &env);
    try std.testing.expectEqual(@as(?u8, 0), r.exit_code);
    const place = if (builtin.os.tag == .windows) "%LOCALAPPDATA%\\cc-ran\\bin" else "~/.local/bin";
    try expectContains(r.stdout, try std.fmt.allocPrint(f.arena(), "PATH: cc-ran が見つかりません。{s} に置いて、PATH に追加してください。\n", .{place}));
}

test "cli doctor: with no hooks seen it shows the plugin install steps" {
    const f = try Fixture.init(.{});
    defer f.deinit();
    const r = try f.runCli(&.{"doctor"}, null);
    try std.testing.expectEqual(@as(?u8, 0), r.exit_code);
    try expectContains(r.stdout, "Hook の受信: なし\n");
    try expectContains(r.stdout, "/plugin marketplace add ");
    try expectContains(r.stdout, "/plugin install cc-ran@cc-ran");
}

test "cli doctor: a hook the daemon has not processed yet counts as seen" {
    const f = try Fixture.init(.{});
    defer f.deinit();
    {
        var store = try Store.open(f.db_path, .read_write_create, 1_000);
        defer store.close();
        try store.insertEvent(.{ .received_at = last_hook_ms, .session_id = "s1", .event = "Stop", .disable_1m = false });
    }
    const r = try f.runCli(&.{"doctor"}, null);
    try std.testing.expectEqual(@as(?u8, 0), r.exit_code);
    try expectContains(r.stdout, "Hook の受信: あり（最後: daemon の処理待ち）\n");
    try expectNotContains(r.stdout, "/plugin install");
}

test "cli doctor: a stale heartbeat is reported as a stopped daemon" {
    const f = try Fixture.init(.{});
    defer f.deinit();
    try sql(f, "UPDATE monitor_state SET daemon_heartbeat_at = 1000");
    const r = try f.runCli(&.{"doctor"}, null);
    try std.testing.expectEqual(@as(?u8, 0), r.exit_code);
    try expectContains(r.stdout, "daemon: 停止中（次の Hook で起動します）\n");
}

test "cli doctor: it changes nothing (same DB bytes and rows, no daemon started)" {
    const f = try Fixture.init(.{});
    defer f.deinit();
    // daemon が止まっていて、未処理のイベントがある状態。「直す」実装なら daemon を起動したくなる。
    try sql(f, "UPDATE monitor_state SET daemon_heartbeat_at = NULL");
    {
        var store = try Store.open(f.db_path, .read_write_create, 1_000);
        defer store.close();
        try store.insertEvent(.{ .received_at = cli.nowMs(), .session_id = "s1", .event = "PreToolUse", .disable_1m = false });
    }
    const state_sql =
        "SELECT quote(daemon_pid) || ',' || quote(daemon_heartbeat_at) || ',' || last_processed_seq || ',' ||" ++
        " hooks_seen || ',' || quote(last_hook_at) || ',' || (SELECT COUNT(*) FROM events) || ',' ||" ++
        " (SELECT COUNT(*) FROM sessions) FROM monitor_state";
    const state_before = f.text(state_sql).?;
    const bytes_before = try readDb(f);

    const r = try f.runCli(&.{"doctor"}, null);
    try std.testing.expectEqual(@as(?u8, 0), r.exit_code);
    cli.sleepMs(1_000);

    try std.testing.expectEqualStrings(state_before, f.text(state_sql).?);
    try std.testing.expect(std.mem.eql(u8, bytes_before, try readDb(f)));
    try std.testing.expectEqual(@as(?i64, null), f.daemonPid());
}

test "cli doctor: without a database it creates nothing and shows the install steps" {
    const f = try Fixture.init(.{ .suppress_daemon = false });
    defer f.deinit();
    const r = try f.runCli(&.{"doctor"}, null);
    try std.testing.expectEqual(@as(?u8, 0), r.exit_code);
    const a = f.arena();
    try expectContains(r.stdout, try std.fmt.allocPrint(a, "データディレクトリ: {s}（まだありません）\n", .{f.home}));
    try expectContains(r.stdout, try std.fmt.allocPrint(a, "DB: {s}（まだありません）\n", .{f.db_path}));
    try expectContains(r.stdout, "daemon: 停止中（次の Hook で起動します）\n");
    try expectContains(r.stdout, "Hook の受信: なし\n");
    try expectContains(r.stdout, "/plugin install cc-ran@cc-ran");
    try std.testing.expect(!f.dbExists());
    try std.testing.expect(!dirExists(f, "home"));
}

test "cli doctor: a read-only DB file is reported as not writable" {
    const f = try Fixture.init(.{});
    defer f.deinit();
    {
        var file = try std.Io.Dir.cwd().openFile(io, f.db_path, .{ .mode = .read_write });
        defer file.close(io);
        const stat = try file.stat(io);
        try file.setPermissions(io, readOnly(stat.permissions));
    }
    const r = try f.runCli(&.{"doctor"}, null);
    try std.testing.expectEqual(@as(?u8, 0), r.exit_code);
    try expectContains(r.stdout, try std.fmt.allocPrint(f.arena(), "DB: {s}（書き込めません）\n", .{f.db_path}));
    // 読むことはできる。
    try expectContains(r.stdout, "daemon: 動作中\n");
}

test "cli doctor: an unreadable DB makes the daemon and hook lines 不明" {
    const f = try Fixture.init(.{ .suppress_daemon = false });
    defer f.deinit();
    try f.tmp.dir.createDirPath(io, "home");
    try f.tmp.dir.writeFile(io, .{ .sub_path = "home/cc-ran.db", .data = not_a_database });

    const r = try f.runCli(&.{"doctor"}, null);
    try std.testing.expectEqual(@as(?u8, 0), r.exit_code);
    try expectContains(r.stdout, "daemon: 不明（DB を読めません: ");
    try expectContains(r.stdout, "Hook の受信: 不明（DB を読めません: ");
}

// ---------------------------------------------------------------------------
// 使い方
// ---------------------------------------------------------------------------

fn expectUsage(r: cli.RunResult) !void {
    try std.testing.expectEqual(@as(?u8, 1), r.exit_code);
    try std.testing.expectEqualStrings("", r.stdout);
    try expectContains(r.stderr, "usage");
    for ([_][]const u8{ "hook", "daemon", "status", "doctor" }) |name| try expectContains(r.stderr, name);
}

test "cli usage: no arguments prints the usage with every subcommand to stderr and exits 1" {
    const f = try Fixture.init(.{});
    defer f.deinit();
    try expectUsage(try f.runCli(&.{}, null));
}

test "cli usage: an unknown subcommand prints the usage and exits 1, never 2" {
    const f = try Fixture.init(.{});
    defer f.deinit();
    try expectUsage(try f.runCli(&.{"frobnicate"}, null));
}
