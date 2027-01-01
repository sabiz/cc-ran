using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Threading;
using CcRan.Ui.Core;

namespace CcRan.Ui.Views;

/// <summary>
/// セッションの一覧ウィンドウ（spec §7.1）。DataContext は <see cref="SessionListViewModel"/>。
/// テストが名前で探す要素：ウィンドウに <c>SessionList</c>、<c>EmptyState</c>、<c>MonitorStoppedBanner</c>、
/// <c>PluginMissingBanner</c>、<c>ContractMismatchBanner</c>、<c>StartDaemonButton</c>、<c>ErrorText</c>、<c>TitleBar</c>、<c>TitleText</c>。
/// 各行に <c>SessionRow</c>、<c>AttentionIcon</c>、<c>AttentionLabel</c>、<c>DisplayName</c>、<c>Cwd</c>、<c>Elapsed</c>、<c>ContextBar</c>、
/// <c>ContextText</c>、<c>EstimatedBadge</c>、<c>Model</c>、<c>Kind</c>。状態の色はクラス（<c>attention-*</c>、<c>context-*</c>）で付ける。
/// 行の左クリックは <see cref="SessionItemViewModel.OpenFolderCommand"/>。ただし、行のメニューを閉じるためのクリックでは開かない。
/// </summary>
public partial class SessionListWindow : Window
{
    /// <summary>いま開いている行のメニュー。</summary>
    private ContextMenu? _openRowMenu;

    /// <summary>行のメニューがいま閉じたところか。閉じた処理が終われば戻す（Esc や項目の選択で閉じたときに残さない）。</summary>
    private bool _rowMenuJustClosed;

    /// <summary>行のメニューを閉じた押下のタイムスタンプ。</summary>
    private ulong? _closingPress;

    /// <summary>いまの押下が行のメニューを閉じたものか（そのクリックはメニューをやめるためのもので、フォルダは開かない）。</summary>
    private bool _pressClosesRowMenu;

    public SessionListWindow()
    {
        InitializeComponent();
        // ContextMenu は、外側のクリックで閉じるときにそのクリックを下の行にも通す。押したときに見分けておく。
        // - メニューはこのハンドラより先に閉じることも（実測）、後に閉じることもあるので、両方を見る。
        // - 同じ押下が、まずメニューを閉じる層に、次に下の行に届く（2 回来る。タイムスタンプは同じ）。
        AddHandler(PointerPressedEvent, OnPointerPressedFirst, RoutingStrategies.Tunnel, handledEventsToo: true);
    }

    private void OnPointerPressedFirst(object? sender, PointerPressedEventArgs e)
    {
        if (_rowMenuJustClosed || _openRowMenu is { IsOpen: true })
        {
            _closingPress = e.Timestamp;
        }

        _rowMenuJustClosed = false;
        _pressClosesRowMenu = _closingPress == e.Timestamp;
    }

    private void OnRowMenuOpened(object? sender, RoutedEventArgs e) => _openRowMenu = sender as ContextMenu;

    private void OnRowMenuClosed(object? sender, RoutedEventArgs e)
    {
        if (ReferenceEquals(_openRowMenu, sender))
        {
            _openRowMenu = null;
        }

        // 外側のクリックで閉じたなら、同じクリックの処理の中で OnPointerPressedFirst がこれを読む。
        // そうでなければ（Esc、項目の選択）、次のクリックより前にここで戻す。
        _rowMenuJustClosed = true;
        Dispatcher.UIThread.Post(() => _rowMenuJustClosed = false);
    }

    private void OnRowTapped(object? sender, TappedEventArgs e)
    {
        if (_pressClosesRowMenu)
        {
            _pressClosesRowMenu = false;
            return;
        }

        if (sender is Control { DataContext: SessionItemViewModel item } && item.OpenFolderCommand.CanExecute(null))
        {
            item.OpenFolderCommand.Execute(null);
        }
    }
}
