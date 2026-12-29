using CommunityToolkit.Mvvm.ComponentModel;

namespace CcRan.Ui.Core;

/// <summary>一覧の 1 行（spec §7.1）。判定はせず、<see cref="SessionRow"/> の値を表示用にするだけ。</summary>
public partial class SessionItemViewModel(SessionRow row, TimeProvider time) : ObservableObject
{
    /// <summary>元の行。</summary>
    public SessionRow Row { get; } = row;

    public string SessionId => Row.SessionId;

    public string DisplayName => Row.DisplayName;

    public string? Cwd => Row.Cwd;

    public Attention Attention => Row.Attention;

    /// <summary>承認待ち / 入力待ち / エラー / 完了 / 作業中 / 待機中 / 終了（知らない値は「不明」）。</summary>
    public string AttentionLabel => throw new NotImplementedException();

    /// <summary>
    /// 今の状態になってからの経過時間。60 秒未満は「12秒」、60 分未満は「3分」、24 時間未満は「2時間」、それ以上は「1日」（切り捨て）。
    /// <c>attention_since</c> が未来なら「0秒」。<see cref="Refresh"/> で更新する。
    /// </summary>
    public string ElapsedText => throw new NotImplementedException();

    /// <summary>コンテキストの使用率（%、小数 1 桁に丸める。例 73.4）。ratio が null なら null。100 を超えてもそのまま。</summary>
    public double? ContextPercent => throw new NotImplementedException();

    public ContextLevel ContextLevel => Row.ContextLevel;

    /// <summary><see cref="WindowSource.Fallback"/> のとき「推定」を出す。</summary>
    public bool IsEstimated => throw new NotImplementedException();

    public string? Model => Row.Model;

    /// <summary>対話 / バックグラウンド / 不明。</summary>
    public string KindLabel => throw new NotImplementedException();

    /// <summary>経過時間を今の時刻で計算し直し、変わっていれば通知する。</summary>
    public void Refresh()
    {
        _ = time;
        throw new NotImplementedException();
    }
}
