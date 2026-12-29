namespace CcRan.Ui.Core;

/// <summary>
/// <c>v_sessions</c> と <c>v_monitor</c> を読む（契約 1.0）。
/// <list type="bullet">
/// <item>読むたびに <c>Mode=ReadOnly;Pooling=False</c> で接続を開き、読み終えたら閉じる。接続を開いたままにしない。</item>
/// <item>DB を作らない、書かない。ファイルがなければ <see cref="SnapshotKind.DatabaseMissing"/>（<c>-wal</c> と <c>-shm</c> も作らない）。</item>
/// <item>列は名前で指定して読む（<c>SELECT *</c> は使わない）。行は <c>sort_rank</c> の順。</item>
/// <item><c>contract_version</c> の major が 1 でなければ <see cref="SnapshotKind.ContractMismatch"/>。行は読まず、<c>Monitor</c> だけ返す。</item>
/// <item>知らない列挙値は <c>Unknown</c> にする。読めないとき（壊れている、ロックなど）は <see cref="SnapshotKind.Unavailable"/>。例外は外に出さない。</item>
/// </list>
/// </summary>
public sealed class SessionDbReader(string databasePath)
{
    /// <summary>読む DB のファイルのパス。</summary>
    public string DatabasePath { get; } = databasePath;

    /// <summary>今の状態を 1 回読む。</summary>
    public Snapshot Read() => throw new NotImplementedException();
}
