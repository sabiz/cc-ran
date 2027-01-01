using Avalonia;
using Avalonia.Controls;
using Avalonia.Headless.XUnit;
using Avalonia.Headless;
using Avalonia.Input;
using ShapePath = Avalonia.Controls.Shapes.Path;
using Avalonia.Threading;
using Avalonia.VisualTree;
using CcRan.Ui.Core;
using CcRan.Ui.Views;
using Microsoft.Extensions.Time.Testing;

namespace CcRan.Ui.Tests;

/// <summary>行の操作を記録する偽物。<see cref="OpenError"/> を入れると開くのに失敗する。</summary>
internal sealed class RecordingSessionActions : ISessionActions
{
    public List<string> Opened { get; } = [];

    public List<string> Copied { get; } = [];

    public string? OpenError { get; set; }

    public bool TryOpenFolder(string path, out string? error)
    {
        Opened.Add(path);
        error = OpenError;
        return error is null;
    }

    public bool TryCopyText(string text, out string? error)
    {
        Copied.Add(text);
        error = null;
        return true;
    }
}

/// <summary>起動の呼び出しを数える偽物。</summary>
internal sealed class CountingStarter : IProcessStarter
{
    public int Calls { get; private set; }

    public bool TryStart(string fileName, string arguments, string workingDirectory, out string? error)
    {
        Calls++;
        error = null;
        return true;
    }
}

public sealed class SessionListWindowTests
{
    private const long Now = 1_800_000_100_000;

    private static readonly MonitorStatus Healthy = new("1.0", DaemonAlive: true, DaemonHeartbeatAt: Now, HooksSeen: true);

    private readonly FakeTimeProvider _time = new(DateTimeOffset.FromUnixTimeMilliseconds(Now));

    private static SessionRow Row(
        string name,
        Attention attention = Attention.Working,
        long sortRank = 0,
        double? ratio = 0.5,
        ContextLevel level = ContextLevel.Ok,
        WindowSource source = WindowSource.Builtin,
        string? cwd = "/work/project",
        SessionKind kind = SessionKind.Interactive) =>
        new("id-" + name, "local", name, cwd, kind, attention, Now - 180_000, null, null, ratio, level, source,
            "claude-opus-5-5", Now, sortRank);

    private static Snapshot Ok(params SessionRow[] rows) => new(SnapshotKind.Ok, Healthy, rows);

    private (SessionListWindow Window, SessionListViewModel Vm) Show(Snapshot snapshot, DaemonLauncher? launcher = null, double width = 640, double height = 600, ISessionActions? actions = null)
    {
        var vm = new SessionListViewModel(_time, launcher, actions);
        vm.Apply(snapshot);
        var window = new SessionListWindow { DataContext = vm, Width = width, Height = height };
        window.Show();
        Layout(window);
        return (window, vm);
    }

    private static void Layout(Window window)
    {
        Dispatcher.UIThread.RunJobs();
        window.UpdateLayout();
        Dispatcher.UIThread.RunJobs();
    }

    private static T Find<T>(Visual root, string name) where T : Control =>
        FindAll<T>(root, name).FirstOrDefault() ?? throw new InvalidOperationException($"{name}（{typeof(T).Name}）が見つかりません。");

    private static List<T> FindAll<T>(Visual root, string name) where T : Control =>
        root.GetVisualDescendants().OfType<T>().Where(control => control.Name == name).ToList();

    private static List<string?> Texts(Visual root, string name) => FindAll<TextBlock>(root, name).Select(text => text.Text).ToList();

    /// <summary>自分と祖先がすべて表示されているか。</summary>
    private static bool Shown(Control control) =>
        control.IsVisible && control.GetVisualAncestors().OfType<Control>().All(ancestor => ancestor.IsVisible);

    [AvaloniaFact]
    public void Window_has_the_app_icon()
    {
        var (window, _) = Show(Ok());
        Assert.NotNull(window.Icon);
    }

    [AvaloniaFact]
    public void Rows_render_in_order()
    {
        var (window, _) = Show(Ok(Row("gamma", sortRank: 0), Row("alpha", sortRank: 1), Row("beta", sortRank: 2)));

        Assert.NotNull(Find<ItemsControl>(window, "SessionList"));
        Assert.Equal(["gamma", "alpha", "beta"], Texts(window, "DisplayName"));
    }

    [AvaloniaFact]
    public void Row_shows_name_label_cwd_elapsed_model_kind()
    {
        var (window, _) = Show(Ok(Row("demo", Attention.Done, kind: SessionKind.Bg, cwd: "/work/demo")));

        Assert.Equal("demo", Find<TextBlock>(window, "DisplayName").Text);
        Assert.Equal("完了", Find<TextBlock>(window, "AttentionLabel").Text);
        Assert.Equal("/work/demo", Find<TextBlock>(window, "Cwd").Text);
        Assert.Equal("3分", Find<TextBlock>(window, "Elapsed").Text);
        Assert.Equal("claude-opus-5-5", Find<TextBlock>(window, "Model").Text);
        Assert.Equal("バックグラウンド", Find<TextBlock>(window, "Kind").Text);
    }

    [AvaloniaFact]
    public void Each_attention_gets_its_class_icon_and_label()
    {
        var attentions = new[]
        {
            Attention.NeedsPermission, Attention.NeedsInput, Attention.Error, Attention.Done,
            Attention.Working, Attention.Idle, Attention.Ended,
        };
        var (window, _) = Show(Ok(attentions.Select((attention, i) => Row("s" + i, attention, sortRank: i)).ToArray()));

        var icons = FindAll<ShapePath>(window, "AttentionIcon");
        Assert.Equal(7, icons.Count);
        string[] expected =
        [
            "attention-needs-permission", "attention-needs-input", "attention-error", "attention-done",
            "attention-working", "attention-idle", "attention-ended",
        ];
        for (var i = 0; i < 7; i++)
        {
            Assert.Contains(expected[i], icons[i].Classes);
        }

        // 色だけに頼らない：アイコンの図形があり、状態名も 7 つとも違う（図形が違うことは Core の
        // Every_attention_has_its_own_icon_path で確かめる）。
        Assert.All(icons, icon => Assert.NotNull(icon.Data));
        Assert.Equal(7, Texts(window, "AttentionLabel").Distinct().Count());
    }

    private static readonly (Attention Attention, string Class)[] AllAttentions =
    [
        (Attention.NeedsPermission, "attention-needs-permission"), (Attention.NeedsInput, "attention-needs-input"),
        (Attention.Error, "attention-error"), (Attention.Done, "attention-done"), (Attention.Working, "attention-working"),
        (Attention.Idle, "attention-idle"), (Attention.Ended, "attention-ended"), (Attention.Unknown, "attention-unknown"),
    ];

    private (SessionListWindow Window, SessionListViewModel Vm) ShowAllAttentions() =>
        Show(Ok(AllAttentions.Select((entry, i) => Row("s" + i, entry.Attention, sortRank: i)).ToArray()));

    private static double Left(Visual control, Visual root) => control.TranslatePoint(new Point(0, 0), root)!.Value.X;

    private static double Right(Visual control, Visual root) => control.TranslatePoint(new Point(control.Bounds.Width, 0), root)!.Value.X;

    private static double Top(Visual control, Visual root) => control.TranslatePoint(new Point(0, 0), root)!.Value.Y;

    [AvaloniaFact]
    public void Each_row_has_a_state_stripe_with_its_class()
    {
        var (window, _) = ShowAllAttentions();

        var stripes = FindAll<Border>(window, "StateStripe");
        Assert.Equal(8, stripes.Count);
        for (var i = 0; i < 8; i++)
        {
            Assert.True(Shown(stripes[i]), $"{AllAttentions[i].Attention} の帯が出ていません");
            Assert.Contains(AllAttentions[i].Class, stripes[i].Classes);
        }

        // Unknown の行にもアイコンが出る。
        Assert.All(FindAll<ShapePath>(window, "AttentionIcon"), icon => Assert.NotNull(icon.Data));
    }

    [AvaloniaFact]
    public void Rows_are_separated_not_boxed()
    {
        var (window, _) = ShowAllAttentions();

        var rows = FindAll<Border>(window, "SessionRow");
        Assert.Equal(8, rows.Count);
        Assert.All(rows, row =>
        {
            Assert.Equal(0, row.BorderThickness.Left);
            Assert.Equal(0, row.BorderThickness.Top);
            Assert.Equal(0, row.BorderThickness.Right);
            Assert.True(row.BorderThickness.Bottom > 0);
        });
    }

    [AvaloniaFact]
    public void Elapsed_sits_on_the_name_line_at_the_right_edge()
    {
        var (window, _) = Show(Ok(Row("demo")), width: 640);

        var name = Find<TextBlock>(window, "DisplayName");
        var elapsed = Find<TextBlock>(window, "Elapsed");
        var row = Find<Border>(window, "SessionRow");
        Assert.True(Math.Abs(Top(elapsed, window) - Top(name, window)) <= 4, "経過時間が名前と同じ行にありません");
        Assert.True(Right(row, window) - Right(elapsed, window) <= 24, "経過時間が右端にそろっていません");
        Assert.True(name.FontSize > Find<TextBlock>(window, "Cwd").FontSize);
    }

    [AvaloniaFact]
    public void Name_and_elapsed_do_not_overlap_at_min_width()
    {
        var (window, _) = Show(Ok(Row("日本語のセッション名（とても長い名前で、一覧の幅を超えるかもしれない）")), width: 360);

        var name = Find<TextBlock>(window, "DisplayName");
        var elapsed = Find<TextBlock>(window, "Elapsed");
        Assert.True(Right(name, window) <= Left(elapsed, window) + 0.5, $"名前の右端 {Right(name, window)} が経過時間の左端 {Left(elapsed, window)} を越えています");
    }

    [AvaloniaFact]
    public void Many_rows_scroll_vertically_without_widening()
    {
        var rows = Enumerable.Range(0, 50).Select(i => Row($"セッション {i}", sortRank: i, cwd: @"C:\Users\テストユーザー\とても長いディレクトリの名前\" + i)).ToArray();
        var (window, _) = Show(Ok(rows), width: 480, height: 400);

        Assert.Equal(480, window.Bounds.Width);
        var scroller = Find<ItemsControl>(window, "SessionList").GetVisualAncestors().OfType<ScrollViewer>().First();
        Assert.True(scroller.Extent.Height > scroller.Viewport.Height, "50 行でも縦にスクロールしません");
        Assert.True(scroller.Extent.Width <= scroller.Viewport.Width + 0.5, "横に広がっています");
    }

    [AvaloniaFact]
    public void Context_bar_value_class_and_text()
    {
        var (window, _) = Show(Ok(Row("warn", ratio: 0.734, level: ContextLevel.Warn)));

        var bar = Find<ProgressBar>(window, "ContextBar");
        Assert.True(Shown(bar));
        Assert.Equal(73.4, bar.Value, 6);
        Assert.Contains("context-warn", bar.Classes);
        Assert.Equal("73.4%", Find<TextBlock>(window, "ContextText").Text);
    }

    [AvaloniaFact]
    public void Context_over_100_percent_keeps_the_bar_inside_and_shows_the_real_number()
    {
        var (window, _) = Show(Ok(Row("over", ratio: 1.5, level: ContextLevel.Critical)));

        var bar = Find<ProgressBar>(window, "ContextBar");
        Assert.True(bar.Value <= bar.Maximum);
        Assert.Contains("context-critical", bar.Classes);
        Assert.Equal("150%", Find<TextBlock>(window, "ContextText").Text);
    }

    [AvaloniaFact]
    public void Context_bar_is_hidden_without_a_ratio()
    {
        var (window, _) = Show(Ok(Row("unknown", ratio: null, level: ContextLevel.Unknown)));

        Assert.False(Shown(Find<ProgressBar>(window, "ContextBar")));
    }

    [AvaloniaFact]
    public void Estimated_badge_only_for_fallback()
    {
        var (window, _) = Show(Ok(Row("guess", source: WindowSource.Fallback, sortRank: 0), Row("known", source: WindowSource.Builtin, sortRank: 1)));

        var badges = FindAll<Control>(window, "EstimatedBadge");
        Assert.Equal(2, badges.Count);
        Assert.True(Shown(badges[0]));
        Assert.False(Shown(badges[1]));
    }

    [AvaloniaFact]
    public void Empty_state_visible_only_when_empty()
    {
        var (empty, _) = Show(Ok());
        Assert.True(Shown(Find<Control>(empty, "EmptyState")));

        var (full, _) = Show(Ok(Row("one")));
        Assert.False(Shown(Find<Control>(full, "EmptyState")));
    }

    [AvaloniaFact]
    public void Healthy_shows_no_banner()
    {
        var (window, _) = Show(Ok(Row("one")));

        Assert.False(Shown(Find<Control>(window, "MonitorStoppedBanner")));
        Assert.False(Shown(Find<Control>(window, "PluginMissingBanner")));
        Assert.False(Shown(Find<Control>(window, "ContractMismatchBanner")));
    }

    [AvaloniaFact]
    public void Stopped_daemon_shows_its_banner_with_the_start_button()
    {
        var (window, _) = Show(new Snapshot(SnapshotKind.Ok, Healthy with { DaemonAlive = false }, []));

        var banner = Find<Control>(window, "MonitorStoppedBanner");
        Assert.True(Shown(banner));
        Assert.True(Shown(Find<Button>(banner, "StartDaemonButton")));
        Assert.False(Shown(Find<Control>(window, "PluginMissingBanner")));
    }

    [AvaloniaFact]
    public void Missing_plugin_shows_its_banner_with_the_doctor_hint()
    {
        var (window, _) = Show(new Snapshot(SnapshotKind.Ok, Healthy with { HooksSeen = false }, []));

        var banner = Find<Control>(window, "PluginMissingBanner");
        Assert.True(Shown(banner));
        var texts = banner.GetVisualDescendants().OfType<TextBlock>().Select(text => text.Text ?? "").ToList();
        Assert.Contains(texts, text => text.Contains("cc-ran doctor"));
        Assert.Contains(texts, text => text.Contains("/plugin install cc-ran@cc-ran"));
    }

    [AvaloniaFact]
    public void Contract_mismatch_shows_only_its_banner()
    {
        var (window, _) = Show(new Snapshot(SnapshotKind.ContractMismatch, new MonitorStatus("2.0", false, null, false), []));

        Assert.True(Shown(Find<Control>(window, "ContractMismatchBanner")));
        Assert.False(Shown(Find<Control>(window, "MonitorStoppedBanner")));
        Assert.False(Shown(Find<Control>(window, "PluginMissingBanner")));
        Assert.False(Shown(Find<Control>(window, "EmptyState")));
    }

    [AvaloniaFact]
    public void Banners_follow_later_snapshots()
    {
        var (window, vm) = Show(Ok(Row("one")));

        vm.Apply(new Snapshot(SnapshotKind.Ok, Healthy with { DaemonAlive = false }, []));
        Layout(window);

        Assert.True(Shown(Find<Control>(window, "MonitorStoppedBanner")));
        Assert.True(Shown(Find<Control>(window, "EmptyState")));
    }

    [AvaloniaFact]
    public void Start_daemon_button_runs_the_command()
    {
        var starter = new CountingStarter();
        var dataDir = Path.Combine(Path.GetTempPath(), "cc-ran-ui-tests", "window-start");
        var (window, _) = Show(new Snapshot(SnapshotKind.Ok, Healthy with { DaemonAlive = false }, []), new DaemonLauncher(starter, dataDir));

        // ヘッドレスのマウスで、ボタンの真ん中を押して離す（実際のクリックと同じ経路で Command が動く）。
        var button = Find<Button>(window, "StartDaemonButton");
        var center = button.TranslatePoint(new Point(button.Bounds.Width / 2, button.Bounds.Height / 2), window)!.Value;
        window.MouseDown(center, MouseButton.Left);
        window.MouseUp(center, MouseButton.Left);

        Assert.Equal(1, starter.Calls);
    }

    [AvaloniaFact]
    public void ErrorText_shows_last_error()
    {
        var (window, vm) = Show(Ok(Row("one")));
        Assert.False(Shown(Find<TextBlock>(window, "ErrorText")));

        vm.Apply(new Snapshot(SnapshotKind.Unavailable, null, []));
        Layout(window);

        var error = Find<TextBlock>(window, "ErrorText");
        Assert.True(Shown(error));
        Assert.Equal(SessionListViewModel.ReadErrorMessage, error.Text);
    }

    [AvaloniaFact]
    public void Elapsed_text_follows_Tick()
    {
        var (window, vm) = Show(Ok(Row("one")));
        _time.Advance(TimeSpan.FromMinutes(2));

        vm.Tick();
        Layout(window);

        Assert.Equal("5分", Find<TextBlock>(window, "Elapsed").Text);
    }

    [AvaloniaFact]
    public void Long_japanese_text_does_not_widen_window()
    {
        // Review Focus 4。japanese-long.sql と同じ形の、日本語の長い名前と長い cwd。
        var longCwd = @"C:\Users\テストユーザー\Documents\" + string.Concat(Enumerable.Repeat(@"とても長いディレクトリの名前\", 12)) + "プロジェクト";
        var (window, _) = Show(
            Ok(Row("日本語のセッション名（とても長い名前で、一覧の幅を超えるかもしれない）", cwd: longCwd)),
            width: 480);

        Assert.Equal(480, window.Bounds.Width);
        var cwd = Find<TextBlock>(window, "Cwd");
        Assert.NotEqual(Avalonia.Media.TextTrimming.None, cwd.TextTrimming);
        Assert.NotEqual(Avalonia.Media.TextTrimming.None, Find<TextBlock>(window, "DisplayName").TextTrimming);
        foreach (var control in window.GetVisualDescendants().OfType<Control>().Where(Shown))
        {
            var right = control.TranslatePoint(new Point(control.Bounds.Width, 0), window)?.X ?? 0;
            Assert.True(right <= 480.5, $"{control.GetType().Name} {control.Name} の右端が {right}");
        }
    }

    [AvaloniaTheory]
    [InlineData("MonitorStoppedBanner", "監視停止中", "daemon が動いていないので、表示が古いかもしれません。次の Hook で起動します。")]
    [InlineData("PluginMissingBanner", "プラグイン未導入", "まだ Hook を受け取っていません。Claude Code で次の 2 つを実行してください。")]
    [InlineData("ContractMismatchBanner", "バージョン不一致", "監視側（cc-ran）と UI（cc-ran-ui）の版が合いません。両方を同じリリースにそろえてください。")]
    public void Banners_have_icon_title_and_body(string bannerName, string title, string body)
    {
        var snapshot = bannerName == "ContractMismatchBanner"
            ? new Snapshot(SnapshotKind.ContractMismatch, new MonitorStatus("2.0", false, null, false), [])
            : new Snapshot(SnapshotKind.DatabaseMissing, null, []);
        var (window, _) = Show(snapshot);

        var banner = Find<Border>(window, bannerName);
        Assert.True(Shown(banner));
        Assert.NotNull(Find<ShapePath>(banner, "BannerIcon").Data);
        var titleText = Find<TextBlock>(banner, "BannerTitle");
        Assert.Equal(title, titleText.Text);
        Assert.True(titleText.FontWeight >= Avalonia.Media.FontWeight.SemiBold, "見出しが太字ではありません");
        Assert.Equal(body, Find<TextBlock>(banner, "BannerBody").Text);
    }

    [AvaloniaFact]
    public void Start_button_sits_right_of_the_banner_text()
    {
        var (window, _) = Show(new Snapshot(SnapshotKind.Ok, Healthy with { DaemonAlive = false }, []));

        var banner = Find<Border>(window, "MonitorStoppedBanner");
        var body = Find<TextBlock>(banner, "BannerBody");
        var button = Find<Button>(banner, "StartDaemonButton");
        Assert.True(Left(button, window) >= Right(body, window) - 0.5, $"ボタンの左端 {Left(button, window)} が本文の右端 {Right(body, window)} より左にあります");
    }

    [AvaloniaFact]
    public void Window_extends_into_the_title_bar_and_keeps_system_buttons()
    {
        var (window, _) = Show(Ok());

        Assert.True(window.ExtendClientAreaToDecorationsHint);
        Assert.Equal(WindowDecorations.Full, window.WindowDecorations);
    }

    [AvaloniaFact]
    public void Window_cannot_be_maximized_but_can_be_resized_and_minimized()
    {
        var (window, _) = Show(Ok());

        Assert.False(window.CanMaximize);
        Assert.True(window.CanResize);
        Assert.True(window.CanMinimize);
    }

    [AvaloniaFact]
    public void Title_bar_is_draggable_and_shows_the_name()
    {
        var (window, _) = Show(Ok());

        var titleBar = Find<Border>(window, "TitleBar");
        Assert.Equal(WindowDecorationsElementRole.TitleBar, Avalonia.Controls.Chrome.WindowDecorationProperties.GetElementRole(titleBar));
        var title = Find<TextBlock>(titleBar, "TitleText");
        Assert.Equal("cc-ran", title.Text);
        var leftGap = Left(title, window) - Left(titleBar, window);
        var rightGap = Right(titleBar, window) - Right(title, window);
        Assert.True(Math.Abs(leftGap - rightGap) <= 1, $"タイトルが中央にありません（左 {leftGap}、右 {rightGap}）");
    }

    [AvaloniaFact]
    public void Title_bar_is_on_top_of_everything()
    {
        var (window, _) = Show(new Snapshot(SnapshotKind.DatabaseMissing, null, []));

        var titleBar = Find<Border>(window, "TitleBar");
        Assert.Equal(0, Top(titleBar, window), 1);
        Assert.True(titleBar.Bounds.Height >= 32, $"タイトルバーの高さが {titleBar.Bounds.Height}");
        var bottom = Top(titleBar, window) + titleBar.Bounds.Height;
        foreach (var name in new[] { "MonitorStoppedBanner", "PluginMissingBanner", "SessionList" })
        {
            var control = Find<Control>(window, name);
            Assert.True(Top(control, window) >= bottom - 0.5, $"{name} の上端 {Top(control, window)} がタイトルバーの下端 {bottom} より上にあります");
        }
    }

    private static Point CenterOf(Control control, Window window) =>
        control.TranslatePoint(new Point(control.Bounds.Width / 2, control.Bounds.Height / 2), window)!.Value;

    [AvaloniaFact]
    public void Clicking_a_row_opens_its_folder()
    {
        var actions = new RecordingSessionActions();
        var (window, _) = Show(Ok(Row("a", cwd: "/work/a"), Row("b", cwd: "/work/b")), actions: actions);

        var center = CenterOf(FindAll<Border>(window, "SessionRow")[1], window);
        window.MouseDown(center, MouseButton.Left);
        window.MouseUp(center, MouseButton.Left);
        Layout(window);

        Assert.Equal(["/work/b"], actions.Opened);
    }

    [AvaloniaFact]
    public void Clicking_a_row_without_cwd_does_nothing()
    {
        var actions = new RecordingSessionActions();
        var (window, vm) = Show(Ok(Row("a", cwd: null)), actions: actions);

        var center = CenterOf(FindAll<Border>(window, "SessionRow")[0], window);
        window.MouseDown(center, MouseButton.Left);
        window.MouseUp(center, MouseButton.Left);
        Layout(window);

        Assert.Empty(actions.Opened);
        Assert.Null(vm.LastError);
    }

    [AvaloniaFact]
    public void Right_click_does_not_open_the_folder()
    {
        var actions = new RecordingSessionActions();
        var (window, _) = Show(Ok(Row("a", cwd: "/work/a")), actions: actions);

        var center = CenterOf(FindAll<Border>(window, "SessionRow")[0], window);
        window.MouseDown(center, MouseButton.Right);
        window.MouseUp(center, MouseButton.Right);
        Layout(window);

        Assert.Empty(actions.Opened);
    }

    [AvaloniaFact]
    public void Row_menu_opens_the_folder_and_copies_the_path()
    {
        var actions = new RecordingSessionActions();
        var (window, _) = Show(Ok(Row("a", cwd: "/work/a"), Row("b", cwd: "/work/b")), actions: actions);

        var row = FindAll<Border>(window, "SessionRow")[1];
        var menu = row.ContextMenu ?? throw new InvalidOperationException("行に右クリックのメニューがありません。");
        menu.Open(row);
        Layout(window);

        var items = menu.Items.OfType<MenuItem>().ToList();
        Assert.Equal(["フォルダを開く", "パスをコピー"], items.Select(item => item.Header as string));
        foreach (var item in items)
        {
            Assert.True(item.Command?.CanExecute(item.CommandParameter), $"「{item.Header}」が押せません");
            item.Command!.Execute(item.CommandParameter);
        }

        menu.Close();
        Assert.Equal(["/work/b"], actions.Opened);
        Assert.Equal(["/work/b"], actions.Copied);
    }

    [AvaloniaFact]
    public void Row_menu_is_disabled_without_cwd()
    {
        var (window, _) = Show(Ok(Row("a", cwd: null)), actions: new RecordingSessionActions());

        var row = FindAll<Border>(window, "SessionRow")[0];
        var menu = row.ContextMenu ?? throw new InvalidOperationException("行に右クリックのメニューがありません。");
        menu.Open(row);
        Layout(window);

        foreach (var item in menu.Items.OfType<MenuItem>())
        {
            Assert.False(item.Command?.CanExecute(item.CommandParameter) ?? false, $"「{item.Header}」が押せてしまいます");
        }

        menu.Close();
    }

    [AvaloniaFact]
    public void Failed_open_shows_in_ErrorText()
    {
        var actions = new RecordingSessionActions { OpenError = "フォルダが見つかりません：/work/a" };
        var (window, _) = Show(Ok(Row("a", cwd: "/work/a")), actions: actions);

        var center = CenterOf(FindAll<Border>(window, "SessionRow")[0], window);
        window.MouseDown(center, MouseButton.Left);
        window.MouseUp(center, MouseButton.Left);
        Layout(window);

        var error = Find<TextBlock>(window, "ErrorText");
        Assert.True(Shown(error));
        Assert.Equal("フォルダが見つかりません：/work/a", error.Text);
    }

    [AvaloniaFact]
    public void Rows_show_a_hand_cursor()
    {
        var (window, _) = Show(Ok(Row("a")));

        Assert.NotNull(FindAll<Border>(window, "SessionRow")[0].Cursor);
    }

    [AvaloniaFact]
    public void Row_menu_stays_open_across_a_heartbeat()
    {
        var (window, vm) = Show(Ok(Row("a", cwd: "/work/a"), Row("b", cwd: "/work/b")), actions: new RecordingSessionActions());
        var row = FindAll<Border>(window, "SessionRow")[1];
        var menu = row.ContextMenu!;
        menu.Open(row);
        Layout(window);
        Assert.True(menu.IsOpen);

        // daemon の heartbeat だけが進んだ読み取り（行の中身は同じ）。
        vm.Apply(new Snapshot(SnapshotKind.Ok, Healthy with { DaemonHeartbeatAt = Now + 2_000 },
            [Row("a", cwd: "/work/a"), Row("b", cwd: "/work/b")]));
        Layout(window);

        Assert.True(menu.IsOpen, "heartbeat の更新でメニューが閉じました");
        Assert.Same(row, FindAll<Border>(window, "SessionRow")[1]);
        menu.Close();
    }

    [AvaloniaFact]
    public void Row_menu_stays_open_when_a_row_above_goes_away()
    {
        var (window, vm) = Show(Ok(Row("a", cwd: "/work/a"), Row("b", cwd: "/work/b")), actions: new RecordingSessionActions());
        var row = FindAll<Border>(window, "SessionRow")[1];
        var menu = row.ContextMenu!;
        menu.Open(row);
        Layout(window);
        Assert.True(menu.IsOpen);

        // 上のセッション a が終わって一覧から消える。b の位置は変わるが、b 自身は動かしていない。
        vm.Apply(Ok(Row("b", cwd: "/work/b")));
        Layout(window);

        Assert.True(menu.IsOpen, "上の行が消えたときに、下の行のメニューが閉じました");
        Assert.Same(row, Assert.Single(FindAll<Border>(window, "SessionRow")));
        menu.Close();
    }

    [AvaloniaFact]
    public void Clicking_to_close_a_row_menu_does_not_open_a_folder()
    {
        var actions = new RecordingSessionActions();
        var (window, _) = Show(Ok(Row("a", cwd: "/work/a"), Row("b", cwd: "/work/b")), actions: actions);
        var rows = FindAll<Border>(window, "SessionRow");
        var first = CenterOf(rows[0], window);
        var second = CenterOf(rows[1], window);

        window.MouseDown(first, MouseButton.Right);
        window.MouseUp(first, MouseButton.Right);
        Layout(window);
        Assert.True(rows[0].ContextMenu!.IsOpen);

        // メニューをやめるつもりで、別の行を左クリックする。
        window.MouseDown(second, MouseButton.Left);
        window.MouseUp(second, MouseButton.Left);
        Layout(window);

        Assert.False(rows[0].ContextMenu!.IsOpen);
        Assert.Empty(actions.Opened);

        // メニューが閉じた後の左クリックは、いつもどおりフォルダを開く（同じ場所をすぐ押すとダブルクリックになるので、別の行で）。
        window.MouseDown(first, MouseButton.Left);
        window.MouseUp(first, MouseButton.Left);
        Layout(window);

        Assert.Equal(["/work/a"], actions.Opened);
    }

    [AvaloniaFact]
    public void A_click_after_the_menu_closed_without_clicking_opens_the_folder()
    {
        var actions = new RecordingSessionActions();
        var (window, _) = Show(Ok(Row("a", cwd: "/work/a")), actions: actions);
        var row = FindAll<Border>(window, "SessionRow")[0];
        var center = CenterOf(row, window);

        window.MouseDown(center, MouseButton.Right);
        window.MouseUp(center, MouseButton.Right);
        Layout(window);
        Assert.True(row.ContextMenu!.IsOpen);

        // Esc や項目の選択のように、クリック以外で閉じる。
        row.ContextMenu.Close();
        Dispatcher.UIThread.RunJobs();
        Layout(window);

        window.MouseDown(center + new Vector(0, 10), MouseButton.Left);
        window.MouseUp(center + new Vector(0, 10), MouseButton.Left);
        Layout(window);

        Assert.Equal(["/work/a"], actions.Opened);
    }

    [AvaloniaFact]
    public void Row_content_follows_a_change_in_place()
    {
        var (window, vm) = Show(Ok(Row("a", Attention.Working)));
        var row = FindAll<Border>(window, "SessionRow")[0];

        vm.Apply(Ok(Row("a", Attention.NeedsInput)));
        Layout(window);

        Assert.Same(row, FindAll<Border>(window, "SessionRow")[0]);
        Assert.Equal("入力待ち", Find<TextBlock>(row, "AttentionLabel").Text);
        Assert.Contains("attention-needs-input", Find<ShapePath>(row, "AttentionIcon").Classes);
        Assert.DoesNotContain("attention-working", Find<ShapePath>(row, "AttentionIcon").Classes);
    }
}
