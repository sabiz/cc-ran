using System.Runtime.InteropServices;
using Avalonia;
using Avalonia.Media.Imaging;
using Avalonia.Platform;
using CcRan.Ui.Core;

namespace CcRan.Ui;

/// <summary>
/// トレイのアイコン（spec §7.1）。32×32 の円を、最も重い状態の色で塗り、件数を白い数字で重ねる。
/// <list type="bullet">
/// <item>件数 0 は数字なしの灰色の輪。10 以上は <c>9+</c>。</item>
/// <item>文字の描画に頼らず、小さな点の字形で描く（ヘッドレスでも同じピクセルになり、フォントにも依存しない）。</item>
/// </list>
/// </summary>
public static class TrayIconRenderer
{
    public const int Size = 32;

    private const double Center = Size / 2.0;
    private const double Radius = 15.0;
    private const double RingInner = 11.0;
    private const int Scale = 3;

    /// <summary>3×5 の点の字形。各行の下位 3 ビットが左から右。</summary>
    private static readonly Dictionary<char, byte[]> Glyphs = new()
    {
        ['0'] = [0b111, 0b101, 0b101, 0b101, 0b111],
        ['1'] = [0b010, 0b110, 0b010, 0b010, 0b111],
        ['2'] = [0b111, 0b001, 0b111, 0b100, 0b111],
        ['3'] = [0b111, 0b001, 0b111, 0b001, 0b111],
        ['4'] = [0b101, 0b101, 0b111, 0b001, 0b001],
        ['5'] = [0b111, 0b100, 0b111, 0b001, 0b111],
        ['6'] = [0b111, 0b100, 0b111, 0b101, 0b111],
        ['7'] = [0b111, 0b001, 0b001, 0b001, 0b001],
        ['8'] = [0b111, 0b101, 0b111, 0b101, 0b111],
        ['9'] = [0b111, 0b101, 0b111, 0b001, 0b111],
        ['+'] = [0b000, 0b010, 0b111, 0b010, 0b000],
    };

    /// <summary>BGRA（1 ピクセル 4 バイト、行の順）のピクセル列。長さは 32×32×4。</summary>
    public static byte[] RenderPixels(int badgeCount, Attention? top)
    {
        var pixels = new byte[Size * Size * 4];
        var (r, g, b) = ColorOf(badgeCount > 0 ? top : null);
        var filled = badgeCount > 0;

        for (var y = 0; y < Size; y++)
        {
            for (var x = 0; x < Size; x++)
            {
                var distance = Math.Sqrt(Math.Pow(x + 0.5 - Center, 2) + Math.Pow(y + 0.5 - Center, 2));
                var inside = filled ? distance <= Radius : distance <= Radius && distance >= RingInner;
                if (inside)
                {
                    Set(pixels, x, y, r, g, b);
                }
            }
        }

        if (filled)
        {
            DrawText(pixels, badgeCount >= 10 ? "9+" : badgeCount.ToString(System.Globalization.CultureInfo.InvariantCulture));
        }

        return pixels;
    }

    /// <summary><see cref="RenderPixels"/> を 32×32 の画像にしたもの。</summary>
    public static WriteableBitmap Render(int badgeCount, Attention? top)
    {
        var pixels = RenderPixels(badgeCount, top);
        var bitmap = new WriteableBitmap(new PixelSize(Size, Size), new Vector(96, 96), PixelFormat.Bgra8888, AlphaFormat.Premul);
        using var buffer = bitmap.Lock();
        for (var y = 0; y < Size; y++)
        {
            Marshal.Copy(pixels, y * Size * 4, buffer.Address + (y * buffer.RowBytes), Size * 4);
        }

        return bitmap;
    }

    /// <summary>状態の色（一覧ウィンドウの文字の色と同じ）。件数がなければ灰色。</summary>
    private static (byte R, byte G, byte B) ColorOf(Attention? top) => top switch
    {
        Attention.NeedsPermission => (0xC6, 0x28, 0x28),
        Attention.NeedsInput => (0xD8, 0x43, 0x15),
        Attention.Error => (0xAD, 0x14, 0x57),
        Attention.Done => (0x15, 0x65, 0xC0),
        _ => (0x9E, 0x9E, 0x9E),
    };

    private static void DrawText(byte[] pixels, string text)
    {
        const int glyphWidth = 3 * Scale;
        const int glyphHeight = 5 * Scale;
        const int gap = Scale;
        var width = (text.Length * glyphWidth) + ((text.Length - 1) * gap);
        var left = (Size - width) / 2;
        var topY = (Size - glyphHeight) / 2;

        for (var i = 0; i < text.Length; i++)
        {
            var glyph = Glyphs[text[i]];
            var originX = left + (i * (glyphWidth + gap));
            for (var row = 0; row < 5; row++)
            {
                for (var column = 0; column < 3; column++)
                {
                    if ((glyph[row] & (0b100 >> column)) == 0)
                    {
                        continue;
                    }

                    for (var dy = 0; dy < Scale; dy++)
                    {
                        for (var dx = 0; dx < Scale; dx++)
                        {
                            Set(pixels, originX + (column * Scale) + dx, topY + (row * Scale) + dy, 0xFF, 0xFF, 0xFF);
                        }
                    }
                }
            }
        }
    }

    private static void Set(byte[] pixels, int x, int y, byte r, byte g, byte b)
    {
        var offset = ((y * Size) + x) * 4;
        pixels[offset] = b;
        pixels[offset + 1] = g;
        pixels[offset + 2] = r;
        pixels[offset + 3] = 0xFF;
    }
}
