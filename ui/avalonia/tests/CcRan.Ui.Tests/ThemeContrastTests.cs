using Avalonia;
using Avalonia.Controls;
using Avalonia.Headless.XUnit;
using Avalonia.Media;
using ShapePath = Avalonia.Controls.Shapes.Path;
using Avalonia.Styling;
using Avalonia.Threading;
using Avalonia.VisualTree;
using CcRan.Ui.Core;
using CcRan.Ui.Views;
using Microsoft.Extensions.Time.Testing;

namespace CcRan.Ui.Tests;

/// <summary>
/// ライトとダークの両方で、文字が読めること（WCAG のコントラスト比 4.5 以上）と、
/// 文字以外の印（帯、アイコン、バー）が見えること（3 以上、WCAG 1.4.11）。
/// </summary>
public sealed class ThemeContrastTests
{
    private const double MinimumContrast = 4.5;
    private const double MinimumNonTextContrast = 3.0;
    private const long Now = 1_800_000_100_000;

    public static TheoryData<string> Themes => new() { "Light", "Dark" };

    private static ThemeVariant Variant(string name) => name == "Dark" ? ThemeVariant.Dark : ThemeVariant.Light;

    // DatabaseMissing で「監視停止中」と「プラグイン未導入」、Unavailable で ErrorText を出す。
    private static SessionListWindow ShowAllBanners(string theme) =>
        ShowSnapshots(theme, new Snapshot(SnapshotKind.DatabaseMissing, null, []), new Snapshot(SnapshotKind.Unavailable, null, []));

    // 「バージョン不一致」は単独でしか出ない。
    private static SessionListWindow ShowContractMismatch(string theme) =>
        ShowSnapshots(theme, new Snapshot(SnapshotKind.ContractMismatch, new MonitorStatus("2.0", false, null, false), []));

    private static SessionListWindow ShowSnapshots(string theme, params Snapshot[] snapshots)
    {
        var vm = new SessionListViewModel(new FakeTimeProvider());
        foreach (var snapshot in snapshots)
        {
            vm.Apply(snapshot);
        }

        var window = new SessionListWindow { DataContext = vm, Width = 640, Height = 600, RequestedThemeVariant = Variant(theme) };
        window.Show();
        Dispatcher.UIThread.RunJobs();
        window.UpdateLayout();
        return window;
    }

    private static Color Solid(IBrush? brush, string what) =>
        brush is ISolidColorBrush solid ? solid.Color : throw new InvalidOperationException($"{what} が単色のブラシではありません（{brush}）。");

    private static double Luminance(Color color)
    {
        static double Channel(byte value)
        {
            var c = value / 255.0;
            return c <= 0.03928 ? c / 12.92 : Math.Pow((c + 0.055) / 1.055, 2.4);
        }

        return (0.2126 * Channel(color.R)) + (0.7152 * Channel(color.G)) + (0.0722 * Channel(color.B));
    }

    /// <summary>上の色を下の色に重ねた色（透明度を考える）。</summary>
    private static Color Over(Color top, Color bottom)
    {
        var a = top.A / 255.0;
        byte Mix(byte t, byte b) => (byte)Math.Round((t * a) + (b * (1 - a)));
        return Color.FromRgb(Mix(top.R, bottom.R), Mix(top.G, bottom.G), Mix(top.B, bottom.B));
    }

    private static double Contrast(Color a, Color b)
    {
        var (light, dark) = (Math.Max(Luminance(a), Luminance(b)), Math.Min(Luminance(a), Luminance(b)));
        return (light + 0.05) / (dark + 0.05);
    }

    private static Color WindowBackground(Window window) => Over(Solid(window.Background, "ウィンドウの背景"), Colors.Black);

    [AvaloniaTheory]
    [MemberData(nameof(Themes))]
    public void Banner_text_is_readable(string theme)
    {
        // バナーの中身はテンプレートで、表示しているときだけ作られる。表示した状態で見る。
        var shown = new[]
        {
            (ShowAllBanners(theme), "MonitorStoppedBanner"),
            (ShowAllBanners(theme), "PluginMissingBanner"),
            (ShowContractMismatch(theme), "ContractMismatchBanner"),
        };

        foreach (var (window, name) in shown)
        {
            var windowBackground = WindowBackground(window);
            var banner = window.GetVisualDescendants().OfType<Border>().Single(border => border.Name == name);
            var background = Over(Solid(banner.Background, name + " の背景"), windowBackground);
            // ボタンの中の文字はボタン自身の背景の上にあるので、ここでは見ない。
            var texts = banner.GetVisualDescendants().OfType<TextBlock>()
                .Where(text => !text.GetVisualAncestors().OfType<Button>().Any())
                .ToList();
            Assert.NotEmpty(texts);
            foreach (var text in texts)
            {
                var ratio = Contrast(Over(Solid(text.Foreground, name + " の文字"), background), background);
                Assert.True(ratio >= MinimumContrast, $"{theme}：{name} の「{text.Text}」のコントラスト比が {ratio:0.00}");
            }

            var icon = banner.GetVisualDescendants().OfType<ShapePath>().Single(path => path.Name == "BannerIcon");
            var iconRatio = Contrast(Over(Solid(icon.Fill, name + " のアイコン"), background), background);
            Assert.True(iconRatio >= MinimumNonTextContrast, $"{theme}：{name} のアイコンのコントラスト比が {iconRatio:0.00}");
        }
    }

    [AvaloniaTheory]
    [MemberData(nameof(Themes))]
    public void Error_text_is_readable(string theme)
    {
        var window = ShowAllBanners(theme);
        var error = window.GetVisualDescendants().OfType<TextBlock>().Single(text => text.Name == "ErrorText");
        var background = WindowBackground(window);

        var ratio = Contrast(Over(Solid(error.Foreground, "ErrorText"), background), background);

        Assert.True(ratio >= MinimumContrast, $"{theme}：ErrorText のコントラスト比が {ratio:0.00}");
    }

    private static readonly Attention[] AllAttentions =
    [
        Attention.NeedsPermission, Attention.NeedsInput, Attention.Error, Attention.Done,
        Attention.Working, Attention.Idle, Attention.Ended, Attention.Unknown,
    ];

    private static readonly (double? Ratio, ContextLevel Level)[] Contexts =
    [
        (0.3, ContextLevel.Ok), (0.75, ContextLevel.Warn), (0.95, ContextLevel.Critical), (null, ContextLevel.Unknown),
    ];

    /// <summary>8 つの状態を 1 行ずつ。コンテキストは Ok、Warn、Critical、Unknown を順に割り当てる。</summary>
    private static SessionListWindow ShowRows(string theme)
    {
        var vm = new SessionListViewModel(new FakeTimeProvider(DateTimeOffset.FromUnixTimeMilliseconds(Now)));
        var rows = AllAttentions.Select((attention, i) => new SessionRow(
            "id-" + i, "local", "セッション " + i, @"C:\work\project-" + i, SessionKind.Interactive, attention, Now - 180_000,
            null, null, Contexts[i % 4].Ratio, Contexts[i % 4].Level, WindowSource.Builtin, "claude-opus-5-5", Now, i)).ToArray();
        vm.Apply(new Snapshot(SnapshotKind.Ok, new MonitorStatus("1.0", true, Now, true), rows));
        var window = new SessionListWindow { DataContext = vm, Width = 640, Height = 900, RequestedThemeVariant = Variant(theme) };
        window.Show();
        Relayout(window);
        return window;
    }

    private static void Relayout(Window window)
    {
        Dispatcher.UIThread.RunJobs();
        window.UpdateLayout();
        Dispatcher.UIThread.RunJobs();
    }

    private static List<T> Named<T>(Window window, string name) where T : Control =>
        window.GetVisualDescendants().OfType<T>().Where(control => control.Name == name).ToList();

    private static void AssertContrast(string theme, string what, IBrush? brush, Color background, double minimum)
    {
        var ratio = Contrast(Over(Solid(brush, what), background), background);
        Assert.True(ratio >= minimum, $"{theme}：{what} のコントラスト比が {ratio:0.00}（{minimum} 以上が必要）");
    }

    private static void AssertLabelsReadable(string theme, Window window)
    {
        var background = WindowBackground(window);
        var labels = Named<TextBlock>(window, "AttentionLabel");
        Assert.Equal(8, labels.Count);
        foreach (var label in labels)
        {
            AssertContrast(theme, $"状態名「{label.Text}」", label.Foreground, background, MinimumContrast);
        }
    }

    [AvaloniaTheory]
    [MemberData(nameof(Themes))]
    public void State_label_text_is_readable(string theme)
    {
        AssertLabelsReadable(theme, ShowRows(theme));
    }

    [AvaloniaTheory]
    [MemberData(nameof(Themes))]
    public void State_stripe_and_icon_are_visible(string theme)
    {
        var window = ShowRows(theme);
        var background = WindowBackground(window);

        var stripes = Named<Border>(window, "StateStripe");
        var icons = Named<ShapePath>(window, "AttentionIcon");
        Assert.Equal(8, stripes.Count);
        Assert.Equal(8, icons.Count);
        for (var i = 0; i < 8; i++)
        {
            AssertContrast(theme, $"{AllAttentions[i]} の帯", stripes[i].Background, background, MinimumNonTextContrast);
            AssertContrast(theme, $"{AllAttentions[i]} のアイコン", icons[i].Fill, background, MinimumNonTextContrast);
        }
    }

    [AvaloniaTheory]
    [MemberData(nameof(Themes))]
    public void Context_bar_is_visible(string theme)
    {
        var window = ShowRows(theme);
        var background = WindowBackground(window);

        var bars = Named<ProgressBar>(window, "ContextBar").Where(bar => bar.IsVisible).ToList();
        Assert.Equal(6, bars.Count);
        foreach (var bar in bars)
        {
            AssertContrast(theme, $"コンテキストのバー（{string.Join(" ", bar.Classes)}）", bar.Foreground, background, MinimumNonTextContrast);
        }
    }

    [AvaloniaTheory]
    [MemberData(nameof(Themes))]
    public void Secondary_text_is_readable(string theme)
    {
        var window = ShowRows(theme);
        var background = WindowBackground(window);

        foreach (var name in new[] { "Cwd", "Elapsed", "Model", "Kind", "ContextText" })
        {
            var texts = Named<TextBlock>(window, name);
            Assert.Equal(8, texts.Count);
            foreach (var text in texts)
            {
                AssertContrast(theme, $"{name}「{text.Text}」", text.Foreground, background, MinimumContrast);
            }
        }
    }

    [AvaloniaTheory]
    [MemberData(nameof(Themes))]
    public void Title_text_is_readable(string theme)
    {
        var window = ShowRows(theme);
        var title = Named<TextBlock>(window, "TitleText").Single();

        AssertContrast(theme, "タイトル", title.Foreground, WindowBackground(window), MinimumContrast);
    }

    [AvaloniaFact]
    public void Colors_follow_a_theme_change_while_open()
    {
        var window = ShowRows("Light");
        var before = Named<TextBlock>(window, "AttentionLabel").Select(label => Solid(label.Foreground, "状態名")).ToList();

        window.RequestedThemeVariant = ThemeVariant.Dark;
        Relayout(window);

        AssertLabelsReadable("Light→Dark", window);
        var after = Named<TextBlock>(window, "AttentionLabel").Select(label => Solid(label.Foreground, "状態名")).ToList();
        Assert.True(before.Zip(after).Any(pair => pair.First != pair.Second), "テーマを変えても状態名の色が変わりません");
    }
}
