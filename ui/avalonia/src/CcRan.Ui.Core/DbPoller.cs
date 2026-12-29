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

    // 読み取りと通知を 1 つずつ順に行う（タイマーと PollNow が重なっても、通知の順が入れ替わらない）。
    private readonly Lock _gate = new();
    private ITimer? _timer;
    private Snapshot? _last;
    private bool _disposed;

    /// <summary>中身が変わったときの新しい状態。</summary>
    public event Action<Snapshot>? Updated;

    /// <summary>1 回読んで知らせ、タイマーを始める。2 回目以降の呼び出しは何もしない。</summary>
    public void Start()
    {
        lock (_gate)
        {
            if (_disposed || _timer is not null)
            {
                return;
            }

            PollLocked();
            _timer = time.CreateTimer(_ => PollNow(), null, Interval, Interval);
        }
    }

    /// <summary>今すぐ読み、変わっていれば知らせる（テストと手動更新用）。</summary>
    public void PollNow()
    {
        lock (_gate)
        {
            if (!_disposed)
            {
                PollLocked();
            }
        }
    }

    public void Dispose()
    {
        lock (_gate)
        {
            _disposed = true;
            _timer?.Dispose();
            _timer = null;
        }
    }

    private void PollLocked()
    {
        var snapshot = reader.Read();
        if (_last is not null && SameContent(_last, snapshot))
        {
            return;
        }

        _last = snapshot;
        Notify(snapshot);
    }

    private void Notify(Snapshot snapshot)
    {
        if (Updated is not { } handlers)
        {
            return;
        }

        foreach (var handler in handlers.GetInvocationList().Cast<Action<Snapshot>>())
        {
            try
            {
                handler(snapshot);
            }
            catch (Exception)
            {
                // 受け手の失敗でポーリングを止めない。
            }
        }
    }

    /// <summary>Snapshot の record の等価は行のリストを参照で比べるので、中身で比べる。</summary>
    private static bool SameContent(Snapshot a, Snapshot b) =>
        a.Kind == b.Kind && Equals(a.Monitor, b.Monitor) && a.Sessions.SequenceEqual(b.Sessions);
}
