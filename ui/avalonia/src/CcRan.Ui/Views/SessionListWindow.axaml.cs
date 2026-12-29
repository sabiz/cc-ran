using Avalonia.Controls;

namespace CcRan.Ui.Views;

/// <summary>
/// セッションの一覧ウィンドウ（spec §7.1）。DataContext は <see cref="Core.SessionListViewModel"/>。
/// テストが名前で探す要素：ウィンドウに <c>SessionList</c>、<c>EmptyState</c>、<c>MonitorStoppedBanner</c>、
/// <c>PluginMissingBanner</c>、<c>ContractMismatchBanner</c>、<c>StartDaemonButton</c>、<c>ErrorText</c>。
/// 各行に <c>AttentionIcon</c>、<c>AttentionLabel</c>、<c>DisplayName</c>、<c>Cwd</c>、<c>Elapsed</c>、<c>ContextBar</c>、
/// <c>ContextText</c>、<c>EstimatedBadge</c>、<c>Model</c>、<c>Kind</c>。状態の色はクラス（<c>attention-*</c>、<c>context-*</c>）で付ける。
/// </summary>
public partial class SessionListWindow : Window
{
    public SessionListWindow() => InitializeComponent();
}
