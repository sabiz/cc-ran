using CcRan.Ui.Core.Icons;

namespace CcRan.Ui.Core.Tests.Icons;

public sealed class IconPainterTests
{
    internal static (byte R, byte G, byte B, byte A) Px(byte[] p, int size, int x, int y)
    {
        var o = ((y * size) + x) * 4;
        return (p[o + 2], p[o + 1], p[o], p[o + 3]);
    }

    private static (byte R, byte G, byte B, byte A) At(int size, double fx, double fy) =>
        Px(IconPainter.AppIcon(size), size, (int)(fx * size), (int)(fy * size));

    [Theory]
    [InlineData(16)]
    [InlineData(32)]
    [InlineData(256)]
    public void App_icon_has_one_pixel_per_four_bytes(int size) =>
        Assert.Equal(size * size * 4, IconPainter.AppIcon(size).Length);

    [Theory]
    [InlineData(32)]
    [InlineData(256)]
    public void App_icon_corners_are_transparent(int size)
    {
        var p = IconPainter.AppIcon(size);
        Assert.Equal(0, Px(p, size, 0, 0).A);
        Assert.Equal(0, Px(p, size, size - 1, 0).A);
        Assert.Equal(0, Px(p, size, 0, size - 1).A);
        Assert.Equal(0, Px(p, size, size - 1, size - 1).A);
    }

    [Fact]
    public void App_icon_parts_have_their_colors()
    {
        Assert.Equal((0x5C, 0x1D, 0x4F, 0xFF), At(256, 0.10, 0.50)); // 背景
        Assert.Equal((0xFF, 0xFF, 0xFF, 0xFF), At(256, 0.50, 0.20)); // 上の花びら
        Assert.Equal((0xF2, 0xB3, 0xD6, 0xFF), At(256, 0.69, 0.42)); // 右の脇の花びら
        Assert.Equal((0xFF, 0xD5, 0x4F, 0xFF), At(256, 0.50, 0.54)); // 花芯
    }

    [Theory]
    [InlineData(32)]
    [InlineData(256)]
    public void App_icon_edges_are_anti_aliased(int size)
    {
        var p = IconPainter.AppIcon(size);
        var partial = Enumerable.Range(0, size * size).Count(i => p[(i * 4) + 3] is > 0 and < 255);
        Assert.True(partial > 0, "半透明の縁がありません");
    }

    [Fact]
    public void App_icon_is_premultiplied()
    {
        var p = IconPainter.AppIcon(64);
        for (var i = 0; i < p.Length; i += 4)
        {
            Assert.True(p[i] <= p[i + 3] && p[i + 1] <= p[i + 3] && p[i + 2] <= p[i + 3], $"ピクセル {i / 4} が乗算済みではありません");
        }
    }
}
