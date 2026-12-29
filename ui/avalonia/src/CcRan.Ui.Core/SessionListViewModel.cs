using System.Collections.ObjectModel;
using CommunityToolkit.Mvvm.ComponentModel;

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
/// <item>UI スレッドから呼ぶ（<see cref="Sessions"/> を変えるため）。</item>
/// </list>
/// </summary>
public partial class SessionListViewModel(TimeProvider time) : ObservableObject
{
    /// <summary>DB を読めなかったときの <see cref="LastError"/>。</summary>
    public const string ReadErrorMessage = "DB を読めません。次の読み取りでまた試します。";

    public ObservableCollection<SessionItemViewModel> Sessions { get; } = [];

    public int BadgeCount => throw new NotImplementedException();

    /// <summary>件数に含まれる状態のうち最も重いもの。なければ null。</summary>
    public Attention? TopAttention => throw new NotImplementedException();

    public IReadOnlyList<BannerKind> Banners => throw new NotImplementedException();

    /// <summary>読めて、契約も一致し、セッションが 0 件のとき（「起動中のセッションはありません」）。</summary>
    public bool IsEmpty => throw new NotImplementedException();

    /// <summary>利用者に見せるエラー。なければ null。</summary>
    public string? LastError => throw new NotImplementedException();

    public void Apply(Snapshot snapshot)
    {
        _ = (time, snapshot);
        throw new NotImplementedException();
    }

    /// <summary>各行の経過時間の表示を更新する。</summary>
    public void Tick() => throw new NotImplementedException();
}
