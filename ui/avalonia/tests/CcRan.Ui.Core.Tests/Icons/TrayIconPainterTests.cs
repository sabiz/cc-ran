using CcRan.Ui.Core.Icons;

namespace CcRan.Ui.Core.Tests.Icons;

public sealed class TrayIconPainterTests
{
    private const int Size = 32;
    private static readonly int[] Counts = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10];

    [Theory]
    [InlineData(1, "1")]
    [InlineData(9, "9")]
    [InlineData(10, "9+")]
    [InlineData(1234, "9+")]
    [InlineData(int.MaxValue, "9+")]
    public void Badge_text_is_the_count_up_to_9_then_9_plus(int count, string text) =>
        Assert.Equal(text, IconPainter.BadgeText(count));

    [Theory]
    [InlineData(Attention.NeedsPermission, 0xC6, 0x28, 0x28)]
    [InlineData(Attention.NeedsInput, 0xBF, 0x36, 0x0C)]
    [InlineData(Attention.Error, 0xAD, 0x14, 0x57)]
    [InlineData(Attention.Done, 0x15, 0x65, 0xC0)]
    [InlineData(Attention.Working, 0x61, 0x61, 0x61)]
    [InlineData(Attention.Unknown, 0x61, 0x61, 0x61)]
    [InlineData(null, 0x61, 0x61, 0x61)]
    public void Badge_colors_match_the_list(Attention? top, byte r, byte g, byte b) =>
        Assert.Equal((r, g, b), IconPainter.BadgeColor(top));

    [Theory]
    [InlineData(Attention.NeedsPermission)]
    [InlineData(Attention.NeedsInput)]
    [InlineData(Attention.Error)]
    [InlineData(Attention.Done)]
    [InlineData(null)]
    public void Badge_colors_keep_white_text_readable(Attention? top)
    {
        var (r, g, b) = IconPainter.BadgeColor(top);
        static double Lin(byte c) { var s = c / 255.0; return s <= 0.03928 ? s / 12.92 : Math.Pow((s + 0.055) / 1.055, 2.4); }
        var luminance = (0.2126 * Lin(r)) + (0.7152 * Lin(g)) + (0.0722 * Lin(b));
        Assert.True(1.05 / (luminance + 0.05) >= 4.5, $"{top} の白い数字のコントラストが 4.5 未満です");
    }

    [Fact]
    public void Zero_is_the_app_icon() =>
        Assert.Equal(IconPainter.AppIcon(Size), IconPainter.TrayIcon(Size, 0, null));

    [Fact]
    public void Negative_count_is_the_app_icon() =>
        Assert.Equal(IconPainter.AppIcon(Size), IconPainter.TrayIcon(Size, -3, Attention.Done));

    [Theory]
    [InlineData(1)]
    [InlineData(10)]
    public void Badge_fits_in_the_icon(int count)
    {
        var b = IconPainter.Badge(Size, count);
        Assert.True(b.CenterX + b.Radius + b.RingWidth <= Size && b.CenterY + b.Radius + b.RingWidth <= Size, "バッジがはみ出しています");
        Assert.True(b.RingWidth >= 2, "白い縁が細すぎます（2px 以上）");
    }

    [Fact]
    public void Badge_text_fits_inside_the_circle()
    {
        foreach (var count in Counts)
        {
            var b = IconPainter.Badge(Size, count);
            foreach (var (x, y) in new[] { (b.TextLeft, b.TextTop), (b.TextLeft + b.TextWidth, b.TextTop), (b.TextLeft, b.TextTop + b.TextHeight), (b.TextLeft + b.TextWidth, b.TextTop + b.TextHeight) })
            {
                // 円の縁の半透明の帯（幅 1px）に文字がかからないよう、1px 内側に収める。
                Assert.True(Math.Sqrt(Math.Pow(x - b.CenterX, 2) + Math.Pow(y - b.CenterY, 2)) <= b.Radius - 1, $"{count} の文字が円からはみ出しています");
            }
        }
    }

    [Fact]
    public void Badge_text_is_tall_enough_to_read_at_half_size() =>
        Assert.All(Counts, count => Assert.True(IconPainter.Badge(Size, count).TextHeight >= 14, $"{count} の文字が低すぎます（16px で読めません）"));

    [Fact]
    public void Badge_text_lines_up_with_the_16px_grid() =>
        // 32px を 16px に縮めたとき、字形の 1 点（2px）がちょうど 1 ピクセルになるよう、文字の左上を偶数にそろえる。
        Assert.All(Counts, count =>
        {
            var b = IconPainter.Badge(Size, count);
            Assert.True(b.TextLeft % 2 == 0 && b.TextTop % 2 == 0, $"{count} の文字の左上 ({b.TextLeft}, {b.TextTop}) が 16px の格子からずれています（縮めるとにじみます）");
        });

    [Theory]
    [InlineData(1, 0.5)]
    [InlineData(10, 0.3)]
    public void App_icon_stays_mostly_visible(int count, double share)
    {
        var app = IconPainter.AppIcon(Size);
        var tray = IconPainter.TrayIcon(Size, count, Attention.Done);
        var same = Enumerable.Range(0, Size * Size).Count(i => app.AsSpan(i * 4, 4).SequenceEqual(tray.AsSpan(i * 4, 4)));
        Assert.True(same >= share * Size * Size, $"{count} 件でアプリアイコンが {same} / {Size * Size} ピクセルしか残っていません");
    }

    [Theory]
    [InlineData(1, Attention.NeedsPermission)]
    [InlineData(3, Attention.Error)]
    [InlineData(10, Attention.Done)]
    public void Badge_is_filled_with_the_state_color(int count, Attention top)
    {
        var b = IconPainter.Badge(Size, count);
        var p = IconPainter.TrayIcon(Size, count, top);
        var inside = new List<(byte, byte, byte, byte)>();
        for (var y = 0; y < Size; y++)
        {
            for (var x = 0; x < Size; x++)
            {
                var inText = x >= b.TextLeft && x < b.TextLeft + b.TextWidth && y >= b.TextTop && y < b.TextTop + b.TextHeight;
                var d = Math.Sqrt(Math.Pow(x + 0.5 - b.CenterX, 2) + Math.Pow(y + 0.5 - b.CenterY, 2));
                if (!inText && d < b.Radius - 1)
                {
                    inside.Add(IconPainterTests.Px(p, Size, x, y));
                }
            }
        }

        var (r, g, bl) = IconPainter.BadgeColor(top);
        Assert.NotEmpty(inside);
        Assert.All(inside, px => Assert.Equal((r, g, bl, (byte)0xFF), px));
    }

    [Theory]
    [InlineData(1)]
    [InlineData(8)]
    [InlineData(10)]
    public void Text_is_white_on_the_badge(int count)
    {
        var b = IconPainter.Badge(Size, count);
        var p = IconPainter.TrayIcon(Size, count, Attention.NeedsInput);
        var (r, g, bl) = IconPainter.BadgeColor(Attention.NeedsInput);
        var white = 0;
        for (var y = b.TextTop; y < b.TextTop + b.TextHeight; y++)
        {
            for (var x = b.TextLeft; x < b.TextLeft + b.TextWidth; x++)
            {
                var px = IconPainterTests.Px(p, Size, x, y);
                Assert.True(px == (0xFF, 0xFF, 0xFF, 0xFF) || px == (r, g, bl, 0xFF), $"文字の矩形に白とバッジの色以外があります（{x}, {y}）");
                white += px == (0xFF, 0xFF, 0xFF, 0xFF) ? 1 : 0;
            }
        }

        Assert.True(white > 0, "数字がありません");
    }

    [Fact]
    public void Badge_has_a_white_ring_toward_the_icon()
    {
        var b = IconPainter.Badge(Size, 1);
        var p = IconPainter.TrayIcon(Size, 1, Attention.Error);
        // 縁の幅の中央の点に、中心がいちばん近いピクセル。
        var d = b.Radius + (b.RingWidth / 2);
        var x = (int)Math.Round(b.CenterX - (d * Math.Sqrt(0.5)) - 0.5);
        var y = (int)Math.Round(b.CenterY - (d * Math.Sqrt(0.5)) - 0.5);
        var (r, g, bl, a) = IconPainterTests.Px(p, Size, x, y);
        Assert.True(r > 0xD0 && g > 0xD0 && bl > 0xD0 && a == 0xFF, $"バッジの左上に白い縁がありません（{x}, {y}）");
    }

    [Fact]
    public void Every_count_from_1_to_10_looks_different() =>
        Assert.Equal(Counts.Length, Counts.Select(c => Convert.ToHexString(IconPainter.TrayIcon(Size, c, Attention.Done))).Distinct().Count());

    [Fact]
    public void Tray_icon_is_premultiplied()
    {
        foreach (var count in new[] { 1, 10 })
        {
            var p = IconPainter.TrayIcon(Size, count, Attention.NeedsInput);
            for (var i = 0; i < p.Length; i += 4)
            {
                Assert.True(p[i] <= p[i + 3] && p[i + 1] <= p[i + 3] && p[i + 2] <= p[i + 3], $"ピクセル {i / 4} が乗算済みではありません");
            }
        }
    }
}
