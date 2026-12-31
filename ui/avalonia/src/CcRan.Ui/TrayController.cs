using System.ComponentModel;
using Avalonia.Controls;
using CcRan.Ui.Core;
using CommunityToolkit.Mvvm.Input;

namespace CcRan.Ui;

/// <summary>
/// トレイのアイコンと、一覧ウィンドウの開閉（spec §7.1）。UI スレッドで作って使う。
/// <list type="bullet">
/// <item>アイコンは件数と最も重い状態から描き、ViewModel が変わると描き直す。</item>
/// <item>クリックで一覧ウィンドウを開閉する。ウィンドウは 1 つだけ作り、閉じるボタンでは隠すだけ（アプリは終了しない）。</item>
/// <item>メニューは「一覧を開く」「daemon を起動」「daemon を再起動」「終了」。各項目は Command で動く。</item>
/// </list>
/// </summary>
public sealed class TrayController : IDisposable
{
    private readonly SessionListViewModel _vm;
    private readonly Func<Window> _windowFactory;
    private readonly Action _shutdown;
    private (int Count, Attention? Top)? _drawn;
    private bool _quitting;

    public TrayController(SessionListViewModel vm, Func<Window> windowFactory, Action shutdown)
    {
        _vm = vm;
        _windowFactory = windowFactory;
        _shutdown = shutdown;

        var menu = new NativeMenu();
        menu.Items.Add(new NativeMenuItem("一覧を開く") { Command = new RelayCommand(OpenWindow) });
        menu.Items.Add(new NativeMenuItem("daemon を起動") { Command = vm.StartDaemonCommand });
        menu.Items.Add(new NativeMenuItem("daemon を再起動") { Command = vm.RestartDaemonCommand });
        menu.Items.Add(new NativeMenuItem("終了") { Command = new RelayCommand(Quit) });

        Icon = new TrayIcon { Menu = menu, Command = new RelayCommand(ToggleWindow), IsVisible = true };
        Refresh();
        _vm.PropertyChanged += OnViewModelChanged;
    }

    public TrayIcon Icon { get; }

    /// <summary>例：<c>cc-ran - 要対応 3 件</c>、<c>cc-ran - 要対応なし</c>。daemon が止まっていれば <c> / 監視停止中</c> を足す。</summary>
    public string ToolTip { get; private set; } = "cc-ran";

    /// <summary>今のウィンドウ（まだ作っていなければ null）。</summary>
    public Window? Window { get; private set; }

    /// <summary>隠れていれば開いて前に出す。開いていれば隠す。</summary>
    public void ToggleWindow()
    {
        if (Window is { IsVisible: true } window)
        {
            window.Hide();
        }
        else
        {
            OpenWindow();
        }
    }

    /// <summary>ウィンドウを開いて前に出す。</summary>
    public void OpenWindow()
    {
        Window ??= CreateWindow();
        if (Window.WindowState == WindowState.Minimized)
        {
            Window.WindowState = WindowState.Normal;
        }

        Window.Show();
        Window.Activate();
    }

    public void Dispose()
    {
        _vm.PropertyChanged -= OnViewModelChanged;
        Icon.IsVisible = false;
        Icon.Dispose();
    }

    private Window CreateWindow()
    {
        var window = _windowFactory();
        window.Closing += (_, e) =>
        {
            // 閉じるボタンでは隠すだけ。終了のときだけ本当に閉じる。
            if (!_quitting)
            {
                e.Cancel = true;
                window.Hide();
            }
        };
        return window;
    }

    private void Quit()
    {
        _quitting = true;
        _shutdown();
    }

    private void OnViewModelChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName is nameof(SessionListViewModel.BadgeCount) or nameof(SessionListViewModel.TopAttention)
            or nameof(SessionListViewModel.ShowMonitorStopped))
        {
            Refresh();
        }
    }

    private void Refresh()
    {
        var state = (_vm.BadgeCount, _vm.TopAttention);
        if (_drawn != state)
        {
            // 見た目が変わるときだけ描き直す。
            Icon.Icon = new WindowIcon(TrayIconRenderer.Render(state.BadgeCount, state.TopAttention));
            _drawn = state;
        }

        var count = _vm.BadgeCount == 0 ? "要対応なし" : $"要対応 {_vm.BadgeCount} 件";
        ToolTip = $"cc-ran - {count}" + (_vm.ShowMonitorStopped ? " / 監視停止中" : "");
        Icon.ToolTipText = ToolTip;
    }
}
