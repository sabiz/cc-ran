using Avalonia;
using Avalonia.Controls;
using Avalonia.Headless.XUnit;
using Avalonia.Media;
using Avalonia.Styling;
using Avalonia.Threading;
using Avalonia.VisualTree;
using CcRan.Ui.Core;
using CcRan.Ui.Views;
using Microsoft.Extensions.Time.Testing;

namespace CcRan.Ui.Tests;

/// <summary>ライトとダークの両方で、バナーとエラーの文字が読めること（WCAG のコントラスト比 4.5 以上）。</summary>
public sealed class ThemeContrastTests
{
    private const double MinimumContrast = 4.5;

    public static TheoryData<string> Themes => new() { "Light", "Dark" };

    private static ThemeVariant Variant(string name) => name == "Dark" ? ThemeVariant.Dark : ThemeVariant.Light;

    private static SessionListWindow ShowAllBanners(string theme)
    {
        var vm = new SessionListViewModel(new FakeTimeProvider());
        // DatabaseMissing で「監視停止中」と「プラグイン未導入」、Unavailable で ErrorText を出す。
        vm.Apply(new Snapshot(SnapshotKind.DatabaseMissing, null, []));
        vm.Apply(new Snapshot(SnapshotKind.Unavailable, null, []));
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
        var window = ShowAllBanners(theme);
        var windowBackground = WindowBackground(window);

        foreach (var name in new[] { "MonitorStoppedBanner", "PluginMissingBanner", "ContractMismatchBanner" })
        {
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
}
