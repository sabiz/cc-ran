//! OS ごとのプロセス操作（spec §1.3、§12-4、§12-5）。実行中の OS の実装に振り分ける。
//! 実装は windows.zig と macos.zig に書く。ここには振り分けだけを置く。

const builtin = @import("builtin");
const std = @import("std");

const impl = switch (builtin.os.tag) {
    .windows => @import("windows.zig"),
    .macos => @import("macos.zig"),
    else => @compileError("cc-ran の監視側は Windows と macOS だけに対応する"),
};

/// 実行中のプロセスの pid。
pub fn currentPid() !i64 {
    return impl.currentPid();
}

/// pid のプロセスが生きているか。
/// - 0 以下の pid と、OS の pid の範囲を超える pid は、OS に問い合わせずに false。
/// - 存在するが権限がなくて開けないプロセスは、生きているとみなす。
pub fn isAlive(pid: i64) !bool {
    return impl.isAlive(pid);
}

/// プロセスの開始時刻を表す文字列。セッションファイルの `procStart` と比べて、pid の再利用を見分ける。
/// - Windows：作成時刻の FILETIME（100ns 単位）を 10 進の文字列にしたもの。
/// - macOS：`procStart` の形式が未確認なので、常に null（spec §12-5）。
/// - 生きていない pid と、0 以下の pid は null。返す文字列は gpa で確保したもので、呼び出し側が解放する。
pub fn processStart(gpa: std.mem.Allocator, pid: i64) !?[]u8 {
    return impl.processStart(gpa, pid);
}

/// argv を切り離した独立プロセスとして起動し、終了を待たずに戻る（spec §1.3）。
/// - 作業ディレクトリは cwd。ハンドルと stdio は子に引き継がない（Hook の stdout のパイプを持たせない）。
/// - Windows：`DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP | CREATE_NO_WINDOW`、`bInheritHandles = FALSE`。
/// - macOS：`fork` → `setsid` → stdio を `/dev/null` → `chdir` → `exec`。
/// - 動作は Task 8 のテストで確かめる。
pub fn spawnDetached(io: std.Io, gpa: std.mem.Allocator, argv: []const []const u8, cwd: []const u8) !void {
    return impl.spawnDetached(io, gpa, argv, cwd);
}

/// file（stdout か stderr）に UTF-8 の文字列 text を書く（`cc-ran status` と `doctor` の出力）。
/// - Windows で file がコンソールなら、UTF-16 にして WriteConsoleW で書く（コードページに関係なく文字化けしない）。
/// - それ以外（パイプ、ファイル、macOS）は、text のバイト列をそのまま書く。
pub fn writeText(io: std.Io, gpa: std.mem.Allocator, file: std.Io.File, text: []const u8) !void {
    return impl.writeText(io, gpa, file, text);
}

/// epoch ミリ秒 ms の時点での、この PC の現地時刻と UTC の差（秒。日本なら 32400）。
/// - 夏時間のある地域では、その時点で夏時間かどうかを反映する。
/// - Windows：`SystemTimeToTzSpecificLocalTime`（システムのタイムゾーン）。macOS：`localtime_r` の `tm_gmtoff`。
/// - 得られなければ null（呼び出し側は UTC で表示する）。
pub fn utcOffsetSeconds(ms: i64) ?i32 {
    return impl.utcOffsetSeconds(ms);
}
