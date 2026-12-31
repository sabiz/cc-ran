using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Markup.Xaml;
using Avalonia.Threading;
using CcRan.Ui.Core;
using CcRan.Ui.Views;

namespace CcRan.Ui;

/// <summary>
/// トレイに常駐するアプリ（spec §7.1）。起動時にウィンドウは開かず、トレイだけを出す。
/// 終了はトレイの「終了」だけ（ウィンドウを閉じても終わらない）。
/// ヘッドレスのテストでは desktop の lifetime がないので、ここの起動処理は動かない。
/// </summary>
public partial class App : Application
{
    private readonly List<IDisposable> _resources = [];

    public override void Initialize() => AvaloniaXamlLoader.Load(this);

    public override void OnFrameworkInitializationCompleted()
    {
        if (ApplicationLifetime is IClassicDesktopStyleApplicationLifetime desktop)
        {
            desktop.ShutdownMode = ShutdownMode.OnExplicitShutdown;
            Start(desktop);
            desktop.Exit += (_, _) => Stop();
        }

        base.OnFrameworkInitializationCompleted();
    }

    private void Start(IClassicDesktopStyleApplicationLifetime desktop)
    {
        var time = TimeProvider.System;
        var dataDir = DataDirectory.Resolve(
            Environment.GetEnvironmentVariable,
            OperatingSystem.IsWindows(),
            Environment.GetFolderPath(Environment.SpecialFolder.UserProfile));

        // 行の操作のコピーは、開いている一覧ウィンドウのクリップボードを使う。
        SessionListWindow? window = null;
        var actions = new DesktopSessionActions(() => window);
        var vm = new SessionListViewModel(time, new DaemonLauncher(new ProcessStarter(), dataDir), actions);
        var tray = new TrayController(vm, () => window = new SessionListWindow { DataContext = vm }, () => desktop.Shutdown());
        TrayIcon.SetIcons(this, [tray.Icon]);

        // 経過時間の表示を進める（DB の内容が変わらなくても、時間は進む）。
        var ticker = new DispatcherTimer(TimeSpan.FromSeconds(1), DispatcherPriority.Background, (_, _) => vm.Tick());
        ticker.Start();

        // DB を読むのはタイマーのスレッド。結果は UI スレッドで ViewModel に渡す。
        var poller = new DbPoller(new SessionDbReader(DataDirectory.DatabasePath(dataDir)), time);
        var bridge = UiBridge.Connect(poller, vm);
        poller.Start();

        _resources.Add(poller);
        _resources.Add(bridge);
        _resources.Add(new Stopper(ticker.Stop));
        _resources.Add(tray);
    }

    private void Stop()
    {
        foreach (var resource in _resources)
        {
            resource.Dispose();
        }

        _resources.Clear();
    }

    private sealed class Stopper(Action stop) : IDisposable
    {
        public void Dispose() => stop();
    }
}
