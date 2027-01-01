using System.Collections.ObjectModel;
using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;

namespace CcRan.Ui.Core;

/// <summary>一覧ウィンドウとトレイに出すバナーの種類（spec §7.1）。</summary>
public enum BannerKind { None, MonitorStopped, PluginMissing, ContractMismatch }

/// <summary>
/// 一覧ウィンドウとトレイの状態（spec §7.1）。<see cref="Apply"/> で <see cref="Snapshot"/> を受け取る。
/// <list type="bullet">
/// <item>行は受け取った順（<c>sort_rank</c> の順）のまま。並べ替えない。</item>
/// <item>件数は <c>needs_permission</c>、<c>needs_input</c>、<c>error</c>、<c>done</c> の合計。<see cref="TopAttention"/> はそのうち最も重いもの。</item>
/// <item>バナー：DB がない → 監視停止中とプラグイン未導入。daemon が止まっている → 監視停止中。Hook を受け取っていない → プラグイン未導入。契約の major が違う → バージョン不一致だけ（行は出さない）。</item>
/// <item>読めなかったとき（<see cref="SnapshotKind.Unavailable"/>）は、前の表示を残して <see cref="LastError"/> に理由を出す。次に読めたら消す。</item>
/// <item>「daemon を起動」（<see cref="StartDaemonCommand"/>）と「daemon を再起動」（<see cref="RestartDaemonCommand"/>）の失敗は <see cref="LastError"/> に出す。次の起動に成功するか、daemon が動いていると読めたら消す。読み取りのエラーとは別に持ち、読み取りのエラーを優先して出す。</item>
/// <item>行の操作（<see cref="OpenFolder"/>、<see cref="CopyPath"/>）の失敗は <see cref="LastError"/> に出す。次の行の操作に成功したら消す。優先は、読み取り、daemon の起動、行の操作の順。</item>
/// <item>UI スレッドから呼ぶ（<see cref="Sessions"/> を変えるため）。</item>
/// </list>
/// </summary>
public partial class SessionListViewModel(TimeProvider time, DaemonLauncher? launcher = null, ISessionActions? actions = null) : ObservableObject
{
    private RelayCommand? _startDaemonCommand;
    private RelayCommand? _restartDaemonCommand;

    /// <summary>DB を読めなかったときの <see cref="LastError"/>。</summary>
    public const string ReadErrorMessage = "DB を読めません。次の読み取りでまた試します。";

    /// <summary>行の操作が理由なしで失敗したときの <see cref="LastError"/>。</summary>
    public const string ActionErrorMessage = "操作できませんでした。";

    private int _badgeCount;
    private Attention? _topAttention;
    private IReadOnlyList<BannerKind> _banners = [];
    private bool _isEmpty;
    private string? _lastError;
    private string? _readError;
    private string? _launchError;
    private string? _actionError;

    public ObservableCollection<SessionItemViewModel> Sessions { get; } = [];

    public int BadgeCount => _badgeCount;

    /// <summary>件数に含まれる状態のうち最も重いもの。なければ null。</summary>
    public Attention? TopAttention => _topAttention;

    public IReadOnlyList<BannerKind> Banners => _banners;

    /// <summary>読めて、契約も一致し、セッションが 0 件のとき（「起動中のセッションはありません」）。</summary>
    public bool IsEmpty => _isEmpty;

    /// <summary>利用者に見せるエラー。なければ null。</summary>
    public string? LastError => _lastError;

    public void Apply(Snapshot snapshot)
    {
        if (snapshot.Kind == SnapshotKind.Unavailable)
        {
            // 一時的に読めないだけかもしれないので、前の表示を残す。
            _readError = ReadErrorMessage;
            UpdateLastError();
            return;
        }

        _readError = null;
        if (snapshot.Monitor is { DaemonAlive: true })
        {
            // 起動に失敗した後でも、daemon が動いていれば（Hook が起動した場合など）もう案内はいらない。
            _launchError = null;
        }

        UpdateLastError();

        var rows = snapshot.Kind == SnapshotKind.Ok ? snapshot.Sessions : [];
        Reconcile(rows);

        var counted = rows.Where(row => IsCounted(row.Attention)).ToList();
        SetProperty(ref _badgeCount, counted.Count, nameof(BadgeCount));
        SetProperty(ref _topAttention, counted.Count == 0 ? null : counted.Min(row => row.Attention), nameof(TopAttention));
        SetBanners(BannersFor(snapshot));
        SetProperty(ref _isEmpty, snapshot.Kind == SnapshotKind.Ok && rows.Count == 0, nameof(IsEmpty));
    }

    /// <summary>
    /// <see cref="Sessions"/> を rows の順にそろえる。同じ <c>session_id</c> の行は同じ ViewModel のまま中身を変え、
    /// 新しい行は足し、なくなった行は消す（作り直すと、行の右クリックのメニューやマウスの位置が消えるため）。
    /// なくなった行を先に消す。後に回すと、上の行が消えただけで下の行がすべて Move され、表示が作り直される。
    /// </summary>
    private void Reconcile(IReadOnlyList<SessionRow> rows)
    {
        var ids = rows.Select(row => row.SessionId).ToHashSet();
        for (var k = Sessions.Count - 1; k >= 0; k--)
        {
            if (!ids.Contains(Sessions[k].SessionId))
            {
                Sessions.RemoveAt(k);
            }
        }

        for (var i = 0; i < rows.Count; i++)
        {
            var row = rows[i];
            var found = -1;
            for (var j = i; j < Sessions.Count; j++)
            {
                if (Sessions[j].SessionId == row.SessionId)
                {
                    found = j;
                    break;
                }
            }

            if (found < 0)
            {
                Sessions.Insert(i, new SessionItemViewModel(row, time, this));
                continue;
            }

            if (found != i)
            {
                Sessions.Move(found, i);
            }

            Sessions[i].Update(row);
        }

        while (Sessions.Count > rows.Count)
        {
            Sessions.RemoveAt(Sessions.Count - 1);
        }
    }

    /// <summary>「監視停止中」のバナーを出すか（<see cref="Banners"/> から。View の表示用）。</summary>
    public bool ShowMonitorStopped => _banners.Contains(BannerKind.MonitorStopped);

    /// <summary>「プラグイン未導入」のバナーを出すか。</summary>
    public bool ShowPluginMissing => _banners.Contains(BannerKind.PluginMissing);

    /// <summary>「バージョン不一致」のバナーを出すか。</summary>
    public bool ShowContractMismatch => _banners.Contains(BannerKind.ContractMismatch);

    /// <summary><see cref="LastError"/> があるか。</summary>
    public bool HasError => _lastError is not null;

    /// <summary>「daemon を起動」。launcher がなければ実行できない。</summary>
    public IRelayCommand StartDaemonCommand => _startDaemonCommand ??= new RelayCommand(StartDaemon, () => launcher is not null);

    /// <summary>「daemon を再起動」。launcher がなければ実行できない。失敗は「daemon を起動」と同じく <see cref="LastError"/> に出す。</summary>
    public IRelayCommand RestartDaemonCommand => _restartDaemonCommand ??= new RelayCommand(RestartDaemon, () => launcher is not null);

    /// <summary>行の cwd をファイルマネージャーで開く。actions か cwd がなければ何もしない。</summary>
    public void OpenFolder(SessionItemViewModel item)
    {
        if (actions is not null && !string.IsNullOrEmpty(item.Cwd))
        {
            SetActionResult(actions.TryOpenFolder(item.Cwd, out var error), error);
        }
    }

    /// <summary>行の cwd をクリップボードに入れる。actions か cwd がなければ何もしない。</summary>
    public void CopyPath(SessionItemViewModel item)
    {
        if (actions is not null && !string.IsNullOrEmpty(item.Cwd))
        {
            SetActionResult(actions.TryCopyText(item.Cwd, out var error), error);
        }
    }

    /// <summary>行の操作ができるか（actions があるか）。行のコマンドが使う。</summary>
    internal bool CanRunRowActions => actions is not null;

    private void SetActionResult(bool succeeded, string? error)
    {
        _actionError = succeeded ? null : error ?? ActionErrorMessage;
        UpdateLastError();
    }

    /// <summary>各行の経過時間の表示を更新する。</summary>
    public void Tick()
    {
        foreach (var item in Sessions)
        {
            item.Refresh();
        }
    }

    private void StartDaemon()
    {
        if (launcher is null)
        {
            return;
        }

        _launchError = launcher.TryStart(out var error) ? null : error;
        UpdateLastError();
    }

    private void RestartDaemon()
    {
        if (launcher is null)
        {
            return;
        }

        _launchError = launcher.TryRestart(out var error) ? null : error;
        UpdateLastError();
    }

    /// <summary>読み取りのエラー、daemon の起動のエラー、行の操作のエラーの順に優先して出す。</summary>
    private void UpdateLastError()
    {
        if (SetProperty(ref _lastError, _readError ?? _launchError ?? _actionError, nameof(LastError)))
        {
            OnPropertyChanged(nameof(HasError));
        }
    }

    /// <summary>トレイの件数に含める状態（spec §7.1）。</summary>
    private static bool IsCounted(Attention attention) =>
        attention is Attention.NeedsPermission or Attention.NeedsInput or Attention.Error or Attention.Done;

    private static List<BannerKind> BannersFor(Snapshot snapshot)
    {
        switch (snapshot.Kind)
        {
            case SnapshotKind.ContractMismatch:
                return [BannerKind.ContractMismatch];
            case SnapshotKind.DatabaseMissing:
                // DB がないのは、まだ Hook を一度も受け取っていないということ。
                return [BannerKind.MonitorStopped, BannerKind.PluginMissing];
        }

        var banners = new List<BannerKind>();
        if (snapshot.Monitor is { } monitor)
        {
            if (!monitor.DaemonAlive)
            {
                banners.Add(BannerKind.MonitorStopped);
            }

            if (!monitor.HooksSeen)
            {
                banners.Add(BannerKind.PluginMissing);
            }
        }

        return banners;
    }

    private void SetBanners(List<BannerKind> banners)
    {
        if (!_banners.SequenceEqual(banners))
        {
            _banners = banners;
            OnPropertyChanged(nameof(Banners));
            OnPropertyChanged(nameof(ShowMonitorStopped));
            OnPropertyChanged(nameof(ShowPluginMissing));
            OnPropertyChanged(nameof(ShowContractMismatch));
        }
    }
}
