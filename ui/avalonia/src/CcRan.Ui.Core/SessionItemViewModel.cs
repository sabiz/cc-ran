using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;

namespace CcRan.Ui.Core;

/// <summary>一覧の 1 行（spec §7.1）。判定はせず、<see cref="SessionRow"/> の値を表示用にするだけ。</summary>
public partial class SessionItemViewModel(SessionRow row, TimeProvider time, SessionListViewModel? owner = null) : ObservableObject
{
    /// <summary>「フォルダを開く」（行の左クリックと、右クリックのメニュー）。owner と cwd がなければ実行できない。</summary>
    public IRelayCommand OpenFolderCommand => _openFolderCommand ??= new RelayCommand(() => owner?.OpenFolder(this), CanRunActions);

    /// <summary>「パスをコピー」（右クリックのメニュー）。owner と cwd がなければ実行できない。</summary>
    public IRelayCommand CopyPathCommand => _copyPathCommand ??= new RelayCommand(() => owner?.CopyPath(this), CanRunActions);

    private RelayCommand? _openFolderCommand;
    private RelayCommand? _copyPathCommand;

    private bool CanRunActions() => owner is { CanRunRowActions: true } && !string.IsNullOrEmpty(Cwd);

    private string _elapsedText = FormatElapsed(time.GetUtcNow().ToUnixTimeMilliseconds() - row.AttentionSince);

    /// <summary>元の行（<see cref="Update"/> で同じセッションの新しい行に変わる）。</summary>
    public SessionRow Row { get; private set; } = row;

    /// <summary>
    /// 同じセッションの新しい行に入れ替える。中身が同じなら何もしない。
    /// 変わったら、表示用の値すべての変更を 1 回で知らせ（プロパティ名は空）、コマンドの実行可否も知らせ直す。
    /// </summary>
    internal void Update(SessionRow newRow)
    {
        if (newRow == Row)
        {
            return;
        }

        Row = newRow;
        _elapsedText = FormatElapsed(time.GetUtcNow().ToUnixTimeMilliseconds() - Row.AttentionSince);
        OnPropertyChanged(string.Empty);
        _openFolderCommand?.NotifyCanExecuteChanged();
        _copyPathCommand?.NotifyCanExecuteChanged();
    }

    public string SessionId => Row.SessionId;

    public string DisplayName => Row.DisplayName;

    public string? Cwd => Row.Cwd;

    public Attention Attention => Row.Attention;

    /// <summary>承認待ち / 入力待ち / エラー / 完了 / 作業中 / 待機中 / 終了（知らない値は「不明」）。</summary>
    public string AttentionLabel => Row.Attention switch
    {
        Attention.NeedsPermission => "承認待ち",
        Attention.NeedsInput => "入力待ち",
        Attention.Error => "エラー",
        Attention.Done => "完了",
        Attention.Working => "作業中",
        Attention.Idle => "待機中",
        Attention.Ended => "終了",
        _ => "不明",
    };

    /// <summary>
    /// 今の状態になってからの経過時間。60 秒未満は「12秒」、60 分未満は「3分」、24 時間未満は「2時間」、それ以上は「1日」（切り捨て）。
    /// <c>attention_since</c> が未来なら「0秒」。<see cref="Refresh"/> で更新する。
    /// </summary>
    public string ElapsedText => _elapsedText;

    /// <summary>コンテキストの使用率（%、小数 1 桁に丸める。例 73.4）。ratio が null なら null。100 を超えてもそのまま。</summary>
    public double? ContextPercent => Row.ContextRatio is { } ratio ? Math.Round(ratio * 100, 1, MidpointRounding.AwayFromZero) : null;

    public ContextLevel ContextLevel => Row.ContextLevel;

    /// <summary><see cref="WindowSource.Fallback"/> のとき「推定」を出す。</summary>
    public bool IsEstimated => Row.WindowSource == WindowSource.Fallback;

    public string? Model => Row.Model;

    /// <summary>対話 / バックグラウンド / 不明。</summary>
    public string KindLabel => Row.Kind switch
    {
        SessionKind.Interactive => "対話",
        SessionKind.Bg => "バックグラウンド",
        _ => "不明",
    };

    /// <summary>
    /// 状態のアイコンの図形（SVG のパス記法、16×16 の座標）。7 つの状態と「不明」で、すべて違う。
    /// View は <c>IconGeometry</c> で Geometry にして Path に描く。
    /// </summary>
    public string AttentionIconPath => Row.Attention switch
    {
        // 錠前：承認を求めている。
        Attention.NeedsPermission => "M4,7 L12,7 L12,14 L4,14 Z M5,7 L5,5 A3,3 0 0 1 11,5 L11,7 L9.5,7 L9.5,5 A1.5,1.5 0 0 0 6.5,5 L6.5,7 Z",
        // 吹き出し：返事を待っている。
        Attention.NeedsInput => "M2,2.5 L14,2.5 L14,11 L8,11 L4.5,14 L4.5,11 L2,11 Z",
        // 円に ×（くり抜き）。
        Attention.Error => "M8,1 A7,7 0 1 1 8,15 A7,7 0 1 1 8,1 Z M5.2,4 L8,6.8 L10.8,4 L12,5.2 L9.2,8 L12,10.8 L10.8,12 L8,9.2 L5.2,12 L4,10.8 L6.8,8 L4,5.2 Z",
        // 円にチェック（くり抜き）。
        Attention.Done => "M8,1 A7,7 0 1 1 8,15 A7,7 0 1 1 8,1 Z M3.8,8.4 L5,7.2 L7,9.2 L11,5.2 L12.2,6.4 L7,11.6 Z",
        // 再生：動いている。
        Attention.Working => "M4.5,2.5 L13,8 L4.5,13.5 Z",
        // 一時停止：止まって待っている。
        Attention.Idle => "M4,3 L7,3 L7,13 L4,13 Z M9,3 L12,3 L12,13 L9,13 Z",
        // 停止：終わった。
        Attention.Ended => "M3.5,3.5 L12.5,3.5 L12.5,12.5 L3.5,12.5 Z",
        // 輪：分からない。
        _ => "M8,1 A7,7 0 1 1 8,15 A7,7 0 1 1 8,1 Z M8,4 A4,4 0 1 0 8,12 A4,4 0 1 0 8,4 Z",
    };

    /// <summary>行に付けるスタイルのクラス（例 <c>attention-needs-permission</c>。不明は <c>attention-unknown</c>）。</summary>
    public string AttentionClass => Row.Attention switch
    {
        Attention.NeedsPermission => "attention-needs-permission",
        Attention.NeedsInput => "attention-needs-input",
        Attention.Error => "attention-error",
        Attention.Done => "attention-done",
        Attention.Working => "attention-working",
        Attention.Idle => "attention-idle",
        Attention.Ended => "attention-ended",
        _ => "attention-unknown",
    };

    /// <summary>コンテキストのバーに付けるクラス（<c>context-ok</c>、<c>context-warn</c>、<c>context-critical</c>、<c>context-unknown</c>）。</summary>
    public string ContextClass => Row.ContextLevel switch
    {
        ContextLevel.Ok => "context-ok",
        ContextLevel.Warn => "context-warn",
        ContextLevel.Critical => "context-critical",
        _ => "context-unknown",
    };

    /// <summary>使用率の文字（例 <c>73.4%</c>、<c>150%</c>）。使用率が分からなければ <c>-</c>。</summary>
    public string ContextText =>
        ContextPercent is { } percent ? percent.ToString("0.#", System.Globalization.CultureInfo.InvariantCulture) + "%" : "-";

    /// <summary>バーを出すか（使用率が分かるとき）。</summary>
    public bool HasContext => ContextPercent is not null;

    /// <summary>バーの値。0〜100 に収める（150% でもはみ出さない）。</summary>
    public double ContextBarValue => Math.Clamp(ContextPercent ?? 0, 0, 100);

    /// <summary>経過時間を今の時刻で計算し直し、変わっていれば通知する。</summary>
    public void Refresh() =>
        SetProperty(ref _elapsedText, FormatElapsed(time.GetUtcNow().ToUnixTimeMilliseconds() - Row.AttentionSince), nameof(ElapsedText));

    private static string FormatElapsed(long elapsedMs)
    {
        // 時計が戻って attention_since が未来になっても、負の時間は出さない。
        var seconds = Math.Max(elapsedMs, 0) / 1000;
        return seconds switch
        {
            < 60 => $"{seconds}秒",
            < 3_600 => $"{seconds / 60}分",
            < 86_400 => $"{seconds / 3_600}時間",
            _ => $"{seconds / 86_400}日",
        };
    }
}
