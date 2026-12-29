using Avalonia.Controls;
using CcRan.Ui.Core;

namespace CcRan.Ui;

/// <summary>
/// トレイのアイコンと、一覧ウィンドウの開閉（spec §7.1）。UI スレッドで作って使う。
/// <list type="bullet">
/// <item>アイコンは件数と最も重い状態から描き、ViewModel が変わると描き直す。</item>
/// <item>クリックで一覧ウィンドウを開閉する。ウィンドウは 1 つだけ作り、閉じるボタンでは隠すだけ（アプリは終了しない）。</item>
/// <item>メニューは「一覧を開く」「daemon を起動」「終了」。各項目は Command で動く。</item>
/// </list>
/// </summary>
public sealed class TrayController(SessionListViewModel vm, Func<Window> windowFactory, Action shutdown) : IDisposable
{
    public TrayIcon Icon => throw new NotImplementedException();

    /// <summary>例：<c>cc-ran - 要対応 3 件</c>、<c>cc-ran - 要対応なし</c>。daemon が止まっていれば <c> / 監視停止中</c> を足す。</summary>
    public string ToolTip => throw new NotImplementedException();

    /// <summary>今のウィンドウ（まだ作っていなければ null）。</summary>
    public Window? Window => throw new NotImplementedException();

    /// <summary>隠れていれば開いて前に出す。開いていれば隠す。</summary>
    public void ToggleWindow()
    {
        _ = (vm, windowFactory, shutdown);
        throw new NotImplementedException();
    }

    /// <summary>ウィンドウを開いて前に出す。</summary>
    public void OpenWindow() => throw new NotImplementedException();

    public void Dispose() => throw new NotImplementedException();
}
