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
/// <item>円の縁は、1 ピクセルを 4×4 に分けて円に入る割合で半透明にする（アンチエイリアス）。</item>
/// <item>文字の描画に頼らず、5×7 の点の字形で描く（ヘッドレスでも同じピクセルになり、フォントにも依存しない）。</item>
/// <item>ピクセルは乗算済みアルファ（<see cref="AlphaFormat.Premul"/>）。</item>
/// </list>
/// </summary>
public static class TrayIconRenderer
{
    public const int Size = 32;

    private const double Center = Size / 2.0;
    private const double Radius = 15.0;
    private const double RingInner = 11.0;
    private const int Samples = 4;
    private const int Scale = 2;
    private const int GlyphColumns = 5;
    private const int GlyphRows = 7;

    /// <summary>5×7 の点の字形。各行の下位 5 ビットが左から右。</summary>
    private static readonly Dictionary<char, byte[]> Glyphs = new()
    {
        ['1'] = [0b00100, 0b01100, 0b00100, 0b00100, 0b00100, 0b00100, 0b01110],
        ['2'] = [0b01110, 0b10001, 0b00001, 0b00010, 0b00100, 0b01000, 0b11111],
        ['3'] = [0b11111, 0b00010, 0b00100, 0b00010, 0b00001, 0b10001, 0b01110],
        ['4'] = [0b00010, 0b00110, 0b01010, 0b10010, 0b11111, 0b00010, 0b00010],
        ['5'] = [0b11111, 0b10000, 0b11110, 0b00001, 0b00001, 0b10001, 0b01110],
        ['6'] = [0b00110, 0b01000, 0b10000, 0b11110, 0b10001, 0b10001, 0b01110],
        ['7'] = [0b11111, 0b00001, 0b00010, 0b00100, 0b01000, 0b01000, 0b01000],
        ['8'] = [0b01110, 0b10001, 0b10001, 0b01110, 0b10001, 0b10001, 0b01110],
        ['9'] = [0b01110, 0b10001, 0b10001, 0b01111, 0b00001, 0b00010, 0b01100],
        ['+'] = [0b00000, 0b00100, 0b00100, 0b11111, 0b00100, 0b00100, 0b00000],
    };

    /// <summary>乗算済みアルファの BGRA（1 ピクセル 4 バイト、行の順）のピクセル列。長さは 32×32×4。</summary>
    public static byte[] RenderPixels(int badgeCount, Attention? top)
    {
        var pixels = new byte[Size * Size * 4];
        var (r, g, b) = ColorOf(badgeCount > 0 ? top : null);
        var filled = badgeCount > 0;

        for (var y = 0; y < Size; y++)
        {
            for (var x = 0; x < Size; x++)
            {
                var covered = Coverage(x, y, filled ? 0 : RingInner);
                if (covered > 0)
                {
                    Set(pixels, x, y, r, g, b, covered);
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

    /// <summary>ピクセル (x, y) を 4×4 に分けたうち、半径 inner 以上 Radius 以下に入る点の数（0〜16）。</summary>
    private static int Coverage(int x, int y, double inner)
    {
        var count = 0;
        for (var sy = 0; sy < Samples; sy++)
        {
            for (var sx = 0; sx < Samples; sx++)
            {
                var px = x + ((sx + 0.5) / Samples) - Center;
                var py = y + ((sy + 0.5) / Samples) - Center;
                var distance = Math.Sqrt((px * px) + (py * py));
                if (distance <= Radius && distance >= inner)
                {
                    count++;
                }
            }
        }

        return count;
    }

    private static void DrawText(byte[] pixels, string text)
    {
        const int glyphWidth = GlyphColumns * Scale;
        const int glyphHeight = GlyphRows * Scale;
        const int gap = Scale;
        var width = (text.Length * glyphWidth) + ((text.Length - 1) * gap);
        var left = (Size - width) / 2;
        var topY = (Size - glyphHeight) / 2;

        for (var i = 0; i < text.Length; i++)
        {
            var glyph = Glyphs[text[i]];
            var originX = left + (i * (glyphWidth + gap));
            for (var row = 0; row < GlyphRows; row++)
            {
                for (var column = 0; column < GlyphColumns; column++)
                {
                    if ((glyph[row] & (1 << (GlyphColumns - 1 - column))) == 0)
                    {
                        continue;
                    }

                    for (var dy = 0; dy < Scale; dy++)
                    {
                        for (var dx = 0; dx < Scale; dx++)
                        {
                            Set(pixels, originX + (column * Scale) + dx, topY + (row * Scale) + dy, 0xFF, 0xFF, 0xFF, Samples * Samples);
                        }
                    }
                }
            }
        }
    }

    /// <summary>覆う割合 covered / 16 で、乗算済みアルファの色を置く。</summary>
    private static void Set(byte[] pixels, int x, int y, byte r, byte g, byte b, int covered)
    {
        const int full = Samples * Samples;
        static byte Scaled(int value, int covered) => (byte)(((value * covered) + (full / 2)) / full);

        var offset = ((y * Size) + x) * 4;
        pixels[offset] = Scaled(b, covered);
        pixels[offset + 1] = Scaled(g, covered);
        pixels[offset + 2] = Scaled(r, covered);
        pixels[offset + 3] = Scaled(0xFF, covered);
    }
}
