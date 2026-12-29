//! daemon の 1 回分の処理（spec §1.2、§3、§4、§5.3）。
//! events、セッションファイル、transcript を session_id で統合し、sessions と monitor_state に書く。
//!
//! 1 回の tick の流れ（読むのはトランザクションの外、書くのは最後に 1 つのトランザクションの中）：
//! 1. 読む：sessions の全行、last_processed_seq より後の events（全部）、セッションファイル。
//! 2. events を seq の順に適用する（reducer.apply）。
//! 3. セッションファイルを統合する。
//! 4. 生存確認（pid と procStart）。
//! 5. reconcile（中断したターンと閉じたダイアログを idle に、残っているダイアログを needs_permission にする）。
//! 6. コンテキスト（transcript → モデル、使用量、ウィンドウ、段階）。
//! 7. 表示名。
//! 8. 削除する行を決める（ended の猶予切れ、pid のない行の 24 時間切れ）。
//! 9. 残った行の順位（rank.assign）。
//! 10. BEGIN IMMEDIATE → daemon_pid が ctx.daemon_pid でなければ ROLLBACK して error.DaemonLockLost → 残った行を upsert、消す行を delete、markProcessed、pruneEvents → COMMIT。
//!     途中で失敗したら rollback し、何も書かない（last_processed_seq も進めない）。
//!
//! 統合の規則（すべて session_id がキー）：
//! - events から作る新しい行：attention は reducer.initial(received_at)、origin は local。
//! - events の値：cwd、transcript_path、model は、null でない値が来たら上書きする。
//!   disable_1m は、一度 true が来たら、その行では true のまま（後の false で消さない）。
//!   last_event_seq は適用したイベントの seq、last_activity_at は received_at との大きいほう。
//!   attention は reducer.apply の結果。ended になったら ended_at = received_at、ended でなくなったら ended_at = null。
//! - セッションファイルの値：pid、proc_start は、ファイルの値で上書きする（ファイルが正）。
//!   name はファイルの値（null でなければ）。kind はファイルの値（unknown でなければ）。
//!   cwd は、行の cwd が null のときだけ、ファイルの値を入れる（Hook の値を優先）。
//!   last_activity_at は status_updated_at との大きいほう。
//! - Hook のイベントがまだない行（last_event_seq が null）は、attention をファイルの status で決める：
//!   busy → working、それ以外（idle、waiting、unknown）→ idle（waiting は、この後の reconcile で needs_permission になる）。変わったら attention_since = status_updated_at（なければ now）。
//!   ただし ended の行で、ファイルの pid と proc_start が記録と同じなら、ended のまま。
//! - まだ行のない session_id のファイルは、そのプロセスが死んでいれば（下の生存確認で ended になる条件なら）行を作らない。
//!   猶予切れで消した行が、残ったファイルから生き返らないようにするため。
//! - 同じ session_id のファイルが複数あるときは 1 つだけを使う：プロセスが生きているほう、どちらも同じなら
//!   statusUpdatedAt が新しいほう（null は最も古い）、それも同じなら先に読んだほう。
//! - SessionStart（compact 以外）を適用したら、pid と proc_start を null に戻す。同じ tick のファイルの統合で付け直す。
//!   `--resume` の Hook が新しいファイルより先に届いたとき、終わった古い pid で ended に戻さないため。
//! - 生存確認：ended でなく pid が記録されている行で、prober.isAlive が false、または
//!   記録の proc_start と prober.processStart がどちらも null でなく、異なれば、ended にする
//!   （attention_since = now、ended_at = now、attention_agent_id = null）。
//! - pid の持ち主：この tick のファイルが pid P を別の session_id のものとしていれば、P を記録している（proc_start も同じ）
//!   ended でない行を、同じく ended にする。ファイル名が `<pid>.json` なので、1 つのプロセスのセッションは 1 つ。
//!   `/clear` の後や、SessionEnd が届かなかったときに、古い行が残らないようにするため。
//! - reconcile：すべての行で、そのセッションのファイルがあれば reducer.reconcile(state, status, status_updated_at, now)。
//! - コンテキスト：transcript_path のある行で transcript.readUsage を呼ぶ。読めたら model = usage.model。
//!   used（読めなければ null）と model で context.resolveWindow、context.level を計算する。
//!   ファイルがない、または読めない（OutOfMemory 以外のエラー）なら used は null。
//! - display_name は session_file.displayName(name, cwd, session_id)。
//! - 削除：ended で now - ended_at >= config.ended_grace_ms の行。pid が null で now - last_activity_at >= hook_only_ttl_ms の行。
//! - markProcessed(最後に適用した seq, 適用したイベントの received_at の最大)。イベントがなければ (前の値, null)。
//! - pruneEvents(処理済みの seq, now - event_retention_ms)。
//! - sessions_dir がない、または読めなければ（OutOfMemory 以外のエラー）、ファイルは 0 件として続ける（spec §13）。

const std = @import("std");
const model = @import("../model.zig");
const store_mod = @import("../store.zig");
const context = @import("../context.zig");
const config_mod = @import("../config.zig");
const reducer = @import("../reducer.zig");
const rank = @import("../rank.zig");
const session_file = @import("../sources/session_file.zig");
const transcript = @import("../sources/transcript.zig");

const Io = std.Io;
const Allocator = std.mem.Allocator;
const Store = store_mod.Store;
const SessionRow = store_mod.SessionRow;
const ModelTable = context.ModelTable;
const Config = config_mod.Config;
const AttentionState = model.AttentionState;
const SessionFile = session_file.SessionFile;

/// 1 回の eventsAfter で読む件数。溜まっていれば、なくなるまで繰り返す。
const event_batch_size: u32 = 500;

/// pid が分からない（Hook だけの）行を、最後の活動から消すまでの時間（24 時間）。
pub const hook_only_ttl_ms: i64 = 24 * 60 * 60 * 1000;
/// 処理済みのイベントを残す時間（24 時間、spec §9）。
pub const event_retention_ms: i64 = 24 * 60 * 60 * 1000;

/// プロセスの生存確認。本物は platform を呼び、テストでは偽物に差し替える。
pub const Prober = struct {
    ctx: *anyopaque,
    /// pid のプロセスが生きていれば true。
    isAlive: *const fn (ctx: *anyopaque, pid: i64) bool,
    /// pid のプロセスの開始時刻（不透明な文字列）。分からなければ null。返した値は gpa で確保したもので、呼び出し側が解放する。
    processStart: *const fn (ctx: *anyopaque, gpa: Allocator, pid: i64) ?[]u8,
};

pub const Context = struct {
    io: Io,
    gpa: Allocator,
    store: *Store,
    sessions_dir: []const u8,
    table: ModelTable,
    config: *const Config,
    prober: Prober,
    /// この daemon の pid。tick の書き込みは、monitor_state.daemon_pid がこの値のときだけ行う（spec §5.2）。
    daemon_pid: i64,
};

/// tick の中で扱う 1 セッション分。row は書き込む値、file はこの tick で見つかったセッションファイル。
const Entry = struct {
    row: SessionRow,
    file: ?SessionFile = null,
    deleted: bool = false,
};

/// 1 回分の処理。上の流れと規則のとおり。
pub fn tick(ctx: *Context, now: i64) !void {
    var arena_state = std.heap.ArenaAllocator.init(ctx.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    // 1. 今の sessions の行。session_id で引けるようにする。
    var entries: std.StringArrayHashMapUnmanaged(Entry) = .empty;
    for (try ctx.store.loadSessions(arena)) |row| {
        try entries.put(arena, row.session_id, .{ .row = row });
    }

    // 2. まだ処理していない events を、溜まっている分すべて適用する。
    var processed_seq = try ctx.store.lastProcessedSeq();
    var last_hook_at: ?i64 = null;
    while (true) {
        const events = try ctx.store.eventsAfter(arena, processed_seq, event_batch_size);
        for (events) |stored| {
            const ev = stored.row;
            const gop = try entries.getOrPut(arena, ev.session_id);
            if (!gop.found_existing) {
                gop.value_ptr.* = .{ .row = newRow(ev.session_id, reducer.initial(ev.received_at), ev.received_at) };
            }
            applyEvent(&gop.value_ptr.row, stored.seq, ev);
            processed_seq = stored.seq;
            last_hook_at = @max(last_hook_at orelse ev.received_at, ev.received_at);
        }
        if (events.len < event_batch_size) break;
    }

    // 3. セッションファイルを統合する。読めなければ 0 件（Hook だけで続ける）。
    const files = session_file.scanDir(ctx.io, arena, ctx.sessions_dir) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => &.{},
    };
    // session_id ごとに 1 つを選ぶ。
    var chosen: std.StringArrayHashMapUnmanaged(SessionFile) = .empty;
    for (files) |file| {
        const gop = try chosen.getOrPut(arena, file.session_id);
        if (!gop.found_existing or isBetterFile(ctx, file, gop.value_ptr.*)) gop.value_ptr.* = file;
    }
    // pid → その pid のファイルが示すセッション。
    var owners: std.AutoArrayHashMapUnmanaged(i64, SessionFile) = .empty;
    for (files) |file| try owners.put(arena, file.pid, file);

    for (chosen.values()) |file| {
        if (entries.getPtr(file.session_id)) |entry| {
            mergeFile(entry, file, now);
            continue;
        }
        // 死んだプロセスのファイルからは行を作らない（消した行が生き返らないように）。
        if (isDead(ctx, file.pid, file.proc_start)) continue;
        const at = file.status_updated_at orelse now;
        const gop = try entries.getOrPut(arena, file.session_id);
        gop.value_ptr.* = .{ .row = newRow(file.session_id, reducer.initial(at), at) };
        mergeFile(gop.value_ptr, file, now);
    }

    // 4〜8. 行ごとに、生存確認、reconcile、コンテキスト、表示名、削除の判定。
    var survivors: std.ArrayList(*Entry) = .empty;
    for (entries.values()) |*entry| {
        const row = &entry.row;

        if (row.attention != .ended) {
            if (row.pid) |pid| {
                if (isDead(ctx, pid, row.proc_start) or ownedByOther(&owners, row, pid)) {
                    setState(row, .{ .attention = .ended, .since = now }, now);
                }
            }
        }

        if (entry.file) |file| {
            setState(row, reducer.reconcile(stateOf(row), file.status, file.status_updated_at, now), now);
        }

        try updateContext(ctx, arena, row);
        row.display_name = session_file.displayName(row.name, row.cwd, row.session_id);

        if (shouldDelete(row, ctx.config, now)) {
            entry.deleted = true;
        } else {
            try survivors.append(arena, entry);
        }
    }

    // 9. 残った行の順位。
    const inputs = try arena.alloc(rank.RankInput, survivors.items.len);
    for (survivors.items, inputs) |entry, *input| {
        input.* = .{
            .session_id = entry.row.session_id,
            .attention = entry.row.attention,
            .level = entry.row.context_level,
            .last_activity_at = entry.row.last_activity_at,
        };
    }
    const ranks = try arena.alloc(i64, inputs.len);
    try rank.assign(arena, inputs, ranks);
    for (survivors.items, ranks) |entry, sort_rank| entry.row.sort_rank = sort_rank;

    // 10. 書き込みは 1 つのトランザクションで。失敗したら何も残さない。
    try ctx.store.begin();
    errdefer ctx.store.rollback();
    // ロックを奪われていたら何も書かない（止まっていた daemon が、引き継いだ daemon の結果を上書きしないため）。
    if (!try ctx.store.holdsDaemonLock(ctx.daemon_pid)) return error.DaemonLockLost;
    for (entries.values()) |entry| {
        if (entry.deleted) {
            try ctx.store.deleteSession(entry.row.session_id);
        } else {
            try ctx.store.upsertSession(entry.row);
        }
    }
    try ctx.store.markProcessed(processed_seq, last_hook_at);
    try ctx.store.pruneEvents(processed_seq, now - event_retention_ms);
    try ctx.store.commit();
}

fn newRow(session_id: []const u8, state: AttentionState, at: i64) SessionRow {
    return .{
        .session_id = session_id,
        .display_name = session_id,
        .attention = state.attention,
        .attention_since = state.since,
        .last_activity_at = at,
        .sort_rank = 0,
    };
}

fn stateOf(row: *const SessionRow) AttentionState {
    return .{ .attention = row.attention, .since = row.attention_since, .agent_id = row.attention_agent_id };
}

/// attention を next にする。ended になったときだけ ended_at = ended_at（もとから ended なら動かさない）。
/// ended でなくなったら ended_at = null。
fn setState(row: *SessionRow, next: AttentionState, ended_at: i64) void {
    const was_ended = row.attention == .ended;
    row.attention = next.attention;
    row.attention_since = next.since;
    row.attention_agent_id = next.agent_id;
    if (next.attention != .ended) {
        row.ended_at = null;
    } else if (!was_ended) {
        row.ended_at = ended_at;
    }
}

fn applyEvent(row: *SessionRow, seq: i64, ev: model.EventRow) void {
    if (ev.cwd) |cwd| row.cwd = cwd;
    if (ev.transcript_path) |path| row.transcript_path = path;
    if (ev.model) |model_id| row.model = model_id;
    if (ev.disable_1m orelse false) row.disable_1m = true;
    setState(row, reducer.apply(stateOf(row), ev), ev.received_at);
    // 新しく始まった（compact 以外の）セッションのプロセスは、この後のファイルの統合で決める。
    if (std.mem.eql(u8, ev.event, "SessionStart") and !std.mem.eql(u8, ev.session_start_source orelse "", "compact")) {
        row.pid = null;
        row.proc_start = null;
    }
    row.last_event_seq = seq;
    row.last_activity_at = @max(row.last_activity_at, ev.received_at);
}

fn mergeFile(entry: *Entry, file: SessionFile, now: i64) void {
    const row = &entry.row;
    const same_process = row.pid == file.pid and optionalEql(row.proc_start, file.proc_start);
    row.pid = file.pid;
    row.proc_start = file.proc_start;
    if (file.name) |name| row.name = name;
    if (file.kind != .unknown) row.kind = file.kind;
    if (row.cwd == null) row.cwd = file.cwd;
    if (file.status_updated_at) |updated_at| row.last_activity_at = @max(row.last_activity_at, updated_at);

    // Hook のイベントがまだない行は、ファイルの status で代用する。
    // ended の行は、同じプロセスのファイルが残っているだけなら ended のまま。
    if (row.last_event_seq == null and !(row.attention == .ended and same_process)) {
        const target: model.Attention = if (file.status == .busy) .working else .idle;
        if (target != row.attention) {
            setState(row, .{ .attention = target, .since = file.status_updated_at orelse now }, now);
        }
    }
    entry.file = file;
}

fn optionalEql(a: ?[]const u8, b: ?[]const u8) bool {
    const a_value = a orelse return b == null;
    const b_value = b orelse return false;
    return std.mem.eql(u8, a_value, b_value);
}

/// 同じ session_id の 2 つのファイルで、candidate を current より優先するなら true。
/// プロセスが生きているほう、次に statusUpdatedAt が新しいほう（null は最も古い）。同じなら current のまま。
fn isBetterFile(ctx: *Context, candidate: SessionFile, current: SessionFile) bool {
    const candidate_alive = !isDead(ctx, candidate.pid, candidate.proc_start);
    const current_alive = !isDead(ctx, current.pid, current.proc_start);
    if (candidate_alive != current_alive) return candidate_alive;
    const candidate_at = candidate.status_updated_at orelse return false;
    const current_at = current.status_updated_at orelse return true;
    return candidate_at > current_at;
}

/// この tick のファイルが、row の pid（proc_start も同じ）を別のセッションのものとしていれば true。
fn ownedByOther(owners: *const std.AutoArrayHashMapUnmanaged(i64, SessionFile), row: *const SessionRow, pid: i64) bool {
    const owner = owners.get(pid) orelse return false;
    return !std.mem.eql(u8, owner.session_id, row.session_id) and optionalEql(owner.proc_start, row.proc_start);
}

/// pid が死んでいるか、記録の proc_start と OS の値がどちらもあって異なれば true。
fn isDead(ctx: *Context, pid: i64, recorded_start: ?[]const u8) bool {
    if (!ctx.prober.isAlive(ctx.prober.ctx, pid)) return true;
    const recorded = recorded_start orelse return false;
    const actual = ctx.prober.processStart(ctx.prober.ctx, ctx.gpa, pid) orelse return false;
    defer ctx.gpa.free(actual);
    return !std.mem.eql(u8, recorded, actual);
}

fn updateContext(ctx: *Context, arena: Allocator, row: *SessionRow) !void {
    var used: ?u64 = null;
    if (row.transcript_path) |path| {
        const usage = transcript.readUsage(ctx.io, ctx.gpa, path) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => null,
        };
        if (usage) |u| {
            defer ctx.gpa.free(u.model);
            row.model = try arena.dupe(u8, u.model);
            used = u.used;
        }
    }
    const window = context.resolveWindow(ctx.table, ctx.config, row.model, used, row.disable_1m);
    row.context_used_tokens = if (used) |u| std.math.cast(i64, u) else null;
    row.context_window_tokens = if (window.tokens) |w| std.math.cast(i64, w) else null;
    row.window_source = window.source;
    row.context_level = context.level(used, window.tokens, ctx.config);
}

fn shouldDelete(row: *const SessionRow, config: *const Config, now: i64) bool {
    if (row.attention == .ended) {
        const ended_at = row.ended_at orelse now;
        return now - ended_at >= config.ended_grace_ms;
    }
    return row.pid == null and now - row.last_activity_at >= hook_only_ttl_ms;
}
