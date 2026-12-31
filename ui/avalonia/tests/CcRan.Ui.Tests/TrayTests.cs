using Avalonia.Controls;
using Avalonia.Headless.XUnit;
using Avalonia.Threading;
using CcRan.Ui.Core;
using CcRan.Ui.Views;
using Microsoft.Extensions.Time.Testing;

namespace CcRan.Ui.Tests;

public sealed class TrayIconRendererTests
{
    [AvaloniaFact]
    public void Render_is_32_by_32()
    {
        using var bitmap = TrayIconRenderer.Render(3, Attention.Done);

        Assert.Equal(32, bitmap.PixelSize.Width);
        Assert.Equal(32, bitmap.PixelSize.Height);
        Assert.Equal(32 * 32 * 4, TrayIconRenderer.RenderPixels(3, Attention.Done).Length);
    }

    [Fact]
    public void Render_differs_by_top_attention()
    {
        var images = new[] { Attention.NeedsPermission, Attention.NeedsInput, Attention.Error, Attention.Done }
            .Select(top => Convert.ToHexString(TrayIconRenderer.RenderPixels(1, top)))
            .Append(Convert.ToHexString(TrayIconRenderer.RenderPixels(0, null)))
            .ToList();

        Assert.Equal(images.Count, images.Distinct().Count());
    }

    [Fact]
    public void Render_differs_by_count()
    {
        var images = new[] { 0, 1, 9, 10 }
            .Select(count => Convert.ToHexString(TrayIconRenderer.RenderPixels(count, count == 0 ? null : Attention.Done)))
            .ToList();

        Assert.Equal(4, images.Distinct().Count());
    }

    [Fact]
    public void Ten_and_more_look_the_same()
    {
        Assert.Equal(TrayIconRenderer.RenderPixels(10, Attention.Done), TrayIconRenderer.RenderPixels(99, Attention.Done));
        Assert.Equal(TrayIconRenderer.RenderPixels(10, Attention.Done), TrayIconRenderer.RenderPixels(1234, Attention.Done));
    }

    [Fact]
    public void Corners_are_transparent_and_the_center_is_not()
    {
        var pixels = TrayIconRenderer.RenderPixels(1, Attention.NeedsPermission);
        byte Alpha(int x, int y) => pixels[((y * 32) + x) * 4 + 3];

        Assert.Equal(0, Alpha(0, 0));
        Assert.Equal(0, Alpha(31, 31));
        Assert.Equal(255, Alpha(4, 16));
    }

    [Fact]
    public void Zero_is_a_ring_with_a_transparent_center()
    {
        var pixels = TrayIconRenderer.RenderPixels(0, null);
        byte Alpha(int x, int y) => pixels[((y * 32) + x) * 4 + 3];

        Assert.Equal(0, Alpha(16, 16));
        Assert.Equal(255, Alpha(3, 16));
    }

    /// <summary>白（B=G=R=A=255）のピクセルの座標。</summary>
    private static List<(int X, int Y)> WhitePixels(byte[] pixels)
    {
        var white = new List<(int X, int Y)>();
        for (var y = 0; y < TrayIconRenderer.Size; y++)
        {
            for (var x = 0; x < TrayIconRenderer.Size; x++)
            {
                var offset = ((y * TrayIconRenderer.Size) + x) * 4;
                if (pixels[offset] == 255 && pixels[offset + 1] == 255 && pixels[offset + 2] == 255 && pixels[offset + 3] == 255)
                {
                    white.Add((x, y));
                }
            }
        }

        return white;
    }

    [Theory]
    [InlineData(1, Attention.Done)]
    [InlineData(0, null)]
    public void Circle_edge_is_anti_aliased(int count, Attention? top)
    {
        var pixels = TrayIconRenderer.RenderPixels(count, top);
        var partial = Enumerable.Range(0, TrayIconRenderer.Size * TrayIconRenderer.Size)
            .Count(i => pixels[(i * 4) + 3] is > 0 and < 255);

        Assert.True(partial >= 16, $"縁の半透明のピクセルが {partial} 個");
    }

    [Fact]
    public void Pixels_are_premultiplied()
    {
        var cases = new (int Count, Attention? Top)[]
        {
            (0, null), (1, Attention.NeedsPermission), (5, Attention.NeedsInput), (9, Attention.Error), (10, Attention.Done),
        };

        foreach (var (count, top) in cases)
        {
            var pixels = TrayIconRenderer.RenderPixels(count, top);
            for (var i = 0; i < pixels.Length; i += 4)
            {
                var alpha = pixels[i + 3];
                Assert.True(pixels[i] <= alpha && pixels[i + 1] <= alpha && pixels[i + 2] <= alpha,
                    $"件数 {count}：ピクセル {i / 4} の BGR が A（{alpha}）を超えている");
            }
        }
    }

    [Fact]
    public void Digits_stay_inside_the_circle()
    {
        const double center = TrayIconRenderer.Size / 2.0;
        for (var count = 1; count <= 10; count++)
        {
            var white = WhitePixels(TrayIconRenderer.RenderPixels(count, Attention.Done));
            Assert.NotEmpty(white);
            foreach (var (x, y) in white)
            {
                var distance = Math.Sqrt(Math.Pow(x + 0.5 - center, 2) + Math.Pow(y + 0.5 - center, 2));
                Assert.True(distance <= 13.0, $"件数 {count}：白のピクセル ({x},{y}) が中心から {distance:0.00}px");
            }
        }
    }

    [Fact]
    public void Digits_are_tall_enough()
    {
        var white = WhitePixels(TrayIconRenderer.RenderPixels(8, Attention.Done));
        var height = white.Max(p => p.Y) - white.Min(p => p.Y) + 1;

        Assert.True(height >= 12, $"数字の高さが {height}px");
    }

    [Fact]
    public void Every_count_from_1_to_10_looks_different()
    {
        var images = Enumerable.Range(1, 10)
            .Select(count => Convert.ToHexString(TrayIconRenderer.RenderPixels(count, Attention.Done)))
            .ToList();

        Assert.Equal(10, images.Distinct().Count());
    }
}

public sealed class TrayControllerTests
{
    private const long Now = 1_800_000_100_000;
    private readonly FakeTimeProvider _time = new(DateTimeOffset.FromUnixTimeMilliseconds(Now));

    private static SessionRow Row(string id, Attention attention) =>
        new(id, "local", id, null, SessionKind.Interactive, attention, Now, null, null, null, ContextLevel.Unknown,
            WindowSource.Unknown, null, Now, 0);

    private static Snapshot Ok(bool daemonAlive, params SessionRow[] rows) =>
        new(SnapshotKind.Ok, new MonitorStatus("1.0", daemonAlive, Now, true), rows);

    private sealed class Harness : IDisposable
    {
        public Harness(SessionListViewModel vm)
        {
            Vm = vm;
            Controller = new TrayController(vm, () =>
            {
                WindowsMade++;
                return new SessionListWindow { DataContext = vm };
            }, () => ShutdownCalls++);
        }

        public SessionListViewModel Vm { get; }

        public TrayController Controller { get; }

        public int WindowsMade { get; private set; }

        public int ShutdownCalls { get; private set; }

        public void Dispose() => Controller.Dispose();
    }

    private Harness Make(params SessionRow[] rows)
    {
        var vm = new SessionListViewModel(_time);
        vm.Apply(Ok(daemonAlive: true, rows));
        return new Harness(vm);
    }

    private static NativeMenuItem MenuItem(TrayController controller, string header) =>
        controller.Icon.Menu!.Items.OfType<NativeMenuItem>().Single(item => item.Header == header);

    [AvaloniaFact]
    public void ToolTip_reflects_count()
    {
        using var h = Make(Row("a", Attention.Done), Row("b", Attention.NeedsInput), Row("c", Attention.Working));

        Assert.Equal("cc-ran - 要対応 2 件", h.Controller.ToolTip);
        Assert.Equal("cc-ran - 要対応 2 件", h.Controller.Icon.ToolTipText);

        h.Vm.Apply(Ok(daemonAlive: true));
        Assert.Equal("cc-ran - 要対応なし", h.Controller.ToolTip);
        Assert.Equal("cc-ran - 要対応なし", h.Controller.Icon.ToolTipText);
    }

    [AvaloniaFact]
    public void ToolTip_mentions_a_stopped_daemon()
    {
        using var h = Make(Row("a", Attention.Done));

        h.Vm.Apply(Ok(daemonAlive: false, Row("a", Attention.Done)));

        Assert.Equal("cc-ran - 要対応 1 件 / 監視停止中", h.Controller.ToolTip);
    }

    [AvaloniaFact]
    public void Icon_updates_when_vm_changes()
    {
        using var h = Make(Row("a", Attention.Done));
        var before = h.Controller.Icon.Icon;
        Assert.NotNull(before);

        h.Vm.Apply(Ok(daemonAlive: true, Row("a", Attention.NeedsPermission)));

        Assert.NotSame(before, h.Controller.Icon.Icon);
    }

    [AvaloniaFact]
    public void Icon_is_kept_when_nothing_visible_changes()
    {
        using var h = Make(Row("a", Attention.Done));
        var before = h.Controller.Icon.Icon;

        h.Vm.Apply(Ok(daemonAlive: true, Row("b", Attention.Done)));

        Assert.Same(before, h.Controller.Icon.Icon);

        // 監視停止中になるとツールチップは変わるが、件数と状態が同じなのでアイコンは描き直さない。
        h.Vm.Apply(Ok(daemonAlive: false, Row("b", Attention.Done)));

        Assert.EndsWith("監視停止中", h.Controller.ToolTip);
        Assert.Same(before, h.Controller.Icon.Icon);
    }

    [AvaloniaFact]
    public void Menu_has_open_start_restart_quit()
    {
        using var h = Make();

        Assert.Equal(
            ["一覧を開く", "daemon を起動", "daemon を再起動", "終了"],
            h.Controller.Icon.Menu!.Items.OfType<NativeMenuItem>().Select(item => item.Header));
        Assert.Same(h.Vm.StartDaemonCommand, MenuItem(h.Controller, "daemon を起動").Command);
        Assert.Same(h.Vm.RestartDaemonCommand, MenuItem(h.Controller, "daemon を再起動").Command);
    }

    [AvaloniaFact]
    public void The_window_is_not_opened_at_start()
    {
        using var h = Make();

        Assert.Null(h.Controller.Window);
        Assert.Equal(0, h.WindowsMade);
    }

    [AvaloniaFact]
    public void Toggle_opens_then_hides_window()
    {
        using var h = Make();

        h.Controller.ToggleWindow();
        var window = h.Controller.Window;
        Assert.NotNull(window);
        Assert.True(window.IsVisible);

        h.Controller.ToggleWindow();
        Assert.False(window.IsVisible);

        h.Controller.ToggleWindow();
        Assert.True(window.IsVisible);
        Assert.Same(window, h.Controller.Window);
        Assert.Equal(1, h.WindowsMade);
    }

    [AvaloniaFact]
    public void Open_menu_item_opens_the_window()
    {
        using var h = Make();

        MenuItem(h.Controller, "一覧を開く").Command!.Execute(null);

        Assert.True(h.Controller.Window!.IsVisible);
        // 開いているときにもう一度選んでも、閉じない。
        MenuItem(h.Controller, "一覧を開く").Command!.Execute(null);
        Assert.True(h.Controller.Window!.IsVisible);
    }

    [AvaloniaFact]
    public void Closing_window_hides_instead_of_exiting()
    {
        using var h = Make();
        h.Controller.ToggleWindow();
        var window = h.Controller.Window!;

        window.Close();
        Dispatcher.UIThread.RunJobs();

        Assert.False(window.IsVisible);
        Assert.Equal(0, h.ShutdownCalls);
        h.Controller.ToggleWindow();
        Assert.True(window.IsVisible);
        Assert.Equal(1, h.WindowsMade);
    }

    [AvaloniaFact]
    public void Quit_calls_shutdown()
    {
        using var h = Make();
        h.Controller.ToggleWindow();

        MenuItem(h.Controller, "終了").Command!.Execute(null);

        Assert.Equal(1, h.ShutdownCalls);
    }

    [AvaloniaFact]
    public void Clicking_the_icon_toggles_the_window()
    {
        using var h = Make();

        h.Controller.Icon.Command!.Execute(null);
        Assert.True(h.Controller.Window!.IsVisible);

        h.Controller.Icon.Command!.Execute(null);
        Assert.False(h.Controller.Window!.IsVisible);
    }
}

public sealed class UiBridgeTests
{
    [AvaloniaFact]
    public void Poller_update_reaches_vm_on_ui_thread()
    {
        var root = Path.Combine(Path.GetTempPath(), "cc-ran-ui-tests", Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            var time = new FakeTimeProvider(DateTimeOffset.FromUnixTimeMilliseconds(1_800_000_000_000));
            var vm = new SessionListViewModel(time);
            using var poller = new DbPoller(new SessionDbReader(Path.Combine(root, "cc-ran.db")), time);
            var onUiThread = new List<bool>();
            vm.PropertyChanged += (_, _) => onUiThread.Add(Dispatcher.UIThread.CheckAccess());

            using (UiBridge.Connect(poller, vm))
            {
                // タイマーのスレッドの代わりに、別のスレッドで読む（DB がないので DatabaseMissing）。
                Task.Run(poller.Start).Wait();
                Assert.Empty(vm.Banners);

                Dispatcher.UIThread.RunJobs();

                Assert.Equal([BannerKind.MonitorStopped, BannerKind.PluginMissing], vm.Banners);
                Assert.NotEmpty(onUiThread);
                Assert.All(onUiThread, Assert.True);
            }
        }
        finally
        {
            Directory.Delete(root, recursive: true);
        }
    }

    [AvaloniaFact]
    public void Disposing_the_connection_stops_updates()
    {
        var time = new FakeTimeProvider(DateTimeOffset.FromUnixTimeMilliseconds(1_800_000_000_000));
        var vm = new SessionListViewModel(time);
        using var poller = new DbPoller(new SessionDbReader(Path.Combine(Path.GetTempPath(), "cc-ran-ui-tests", Guid.NewGuid().ToString("N"), "cc-ran.db")), time);

        UiBridge.Connect(poller, vm).Dispose();
        poller.Start();
        Dispatcher.UIThread.RunJobs();

        Assert.Empty(vm.Banners);
    }
}
