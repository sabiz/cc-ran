using Avalonia.Controls;
using Avalonia.Input;
using CcRan.Ui.Core;

namespace CcRan.Ui.Views;

/// <summary>
/// セッションの一覧ウィンドウ（spec §7.1）。DataContext は <see cref="SessionListViewModel"/>。
/// テストが名前で探す要素：ウィンドウに <c>SessionList</c>、<c>EmptyState</c>、<c>MonitorStoppedBanner</c>、
/// <c>PluginMissingBanner</c>、<c>ContractMismatchBanner</c>、<c>StartDaemonButton</c>、<c>ErrorText</c>、<c>TitleBar</c>、<c>TitleText</c>。
/// 各行に <c>SessionRow</c>、<c>AttentionIcon</c>、<c>AttentionLabel</c>、<c>DisplayName</c>、<c>Cwd</c>、<c>Elapsed</c>、<c>ContextBar</c>、
/// <c>ContextText</c>、<c>EstimatedBadge</c>、<c>Model</c>、<c>Kind</c>。状態の色はクラス（<c>attention-*</c>、<c>context-*</c>）で付ける。
/// 行の左クリックは <see cref="SessionItemViewModel.OpenFolderCommand"/>。
/// </summary>
public partial class SessionListWindow : Window
{
    public SessionListWindow() => InitializeComponent();

    private void OnRowTapped(object? sender, TappedEventArgs e)
    {
        if (sender is Control { DataContext: SessionItemViewModel item } && item.OpenFolderCommand.CanExecute(null))
        {
            item.OpenFolderCommand.Execute(null);
        }
    }
}
