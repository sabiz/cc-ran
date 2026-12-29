namespace CcRan.Ui.Core;

/// <summary><c>v_sessions.attention</c>。宣言の順が要対応度の高い順（契約 1.0）。知らない値は <see cref="Unknown"/>。</summary>
public enum Attention { NeedsPermission, NeedsInput, Error, Done, Working, Idle, Ended, Unknown }

/// <summary><c>v_sessions.context_level</c>。知らない値も <see cref="Unknown"/>。</summary>
public enum ContextLevel { Ok, Warn, Critical, Unknown }

/// <summary><c>v_sessions.window_source</c>。<see cref="Fallback"/> のとき UI は「推定」と表示する。</summary>
public enum WindowSource { Config, Builtin, Observed, Fallback, Unknown }

/// <summary><c>v_sessions.kind</c>。</summary>
public enum SessionKind { Interactive, Bg, Unknown }

/// <summary><c>v_sessions</c> の 1 行。時刻は UTC の epoch ミリ秒。</summary>
public sealed record SessionRow(
    string SessionId, string Origin, string DisplayName, string? Cwd, SessionKind Kind,
    Attention Attention, long AttentionSince, long? ContextUsedTokens, long? ContextWindowTokens,
    double? ContextRatio, ContextLevel ContextLevel, WindowSource WindowSource, string? Model,
    long LastActivityAt, long SortRank);

/// <summary><c>v_monitor</c> の 1 行。</summary>
public sealed record MonitorStatus(string ContractVersion, bool DaemonAlive, long? DaemonHeartbeatAt, bool HooksSeen);

/// <summary>1 回の読み取りの結果の種類。</summary>
public enum SnapshotKind
{
    /// <summary>読めて、契約の major も一致した。</summary>
    Ok,
    /// <summary>DB のファイルがない（まだ Hook を受け取っていない、または消された）。</summary>
    DatabaseMissing,
    /// <summary>契約の major が一致しない。<see cref="Snapshot.Sessions"/> は空で、<see cref="Snapshot.Monitor"/> は読める。</summary>
    ContractMismatch,
    /// <summary>ファイルはあるが読めない（壊れている、ロックなど）。</summary>
    Unavailable,
}

/// <summary>DB を 1 回読んだ結果。<see cref="Sessions"/> は <c>sort_rank</c> の順。</summary>
public sealed record Snapshot(SnapshotKind Kind, MonitorStatus? Monitor, IReadOnlyList<SessionRow> Sessions);
