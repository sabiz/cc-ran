namespace CcRan.Ui.Core;

/// <summary>
/// DB を一定の間隔で読み直し、中身が変わったときだけ <see cref="Updated"/> を出す（spec §5.2、§9）。
/// <list type="bullet">
/// <item><see cref="Start"/> で 1 回読んで必ず知らせ、その後は <see cref="Interval"/> ごとに読む（時計は <see cref="TimeProvider"/>）。</item>
/// <item>前回の <see cref="Snapshot"/> と、種類、<see cref="MonitorStatus"/>、行の並びがすべて同じなら知らせない。</item>
/// <item><see cref="Updated"/> はタイマーのスレッドから呼ばれる。受け手の例外は飲み込み、ポーリングを止めない。</item>
/// <item><see cref="Dispose"/> の後は読まず、知らせない。</item>
/// </list>
/// </summary>
public sealed class DbPoller(SessionDbReader reader, TimeProvider time) : IDisposable
{
    /// <summary>読み直す間隔（spec §9）。</summary>
    public static readonly TimeSpan Interval = TimeSpan.FromSeconds(1);

    private readonly SessionDbReader _reader = reader;
    private readonly TimeProvider _time = time;

    /// <summary>中身が変わったときの新しい状態。</summary>
    public event Action<Snapshot>? Updated;

    /// <summary>1 回読んで知らせ、タイマーを始める。</summary>
    public void Start()
    {
        _ = (_reader, _time, Updated);
        throw new NotImplementedException();
    }

    /// <summary>今すぐ読み、変わっていれば知らせる（テストと手動更新用）。</summary>
    public void PollNow() => throw new NotImplementedException();

    public void Dispose() => throw new NotImplementedException();
}
