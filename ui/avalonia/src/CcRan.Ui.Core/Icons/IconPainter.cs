using System.Globalization;

namespace CcRan.Ui.Core.Icons;

/// <summary>
/// cc-ran-ui のアイコン（蘭）を、フォントや画像ライブラリに頼らずピクセル列として描く。
/// トレイ（実行時）と、アイコンのファイルの書き出し（生成ツール）の両方が使う。
/// ピクセルは行の順に 1 つ 4 バイト（B, G, R, A）、色は乗算済みアルファ。
/// </summary>
public static class IconPainter
{
    /// <summary>1 ピクセルを縦横この数に分けて、塗る割合で縁を半透明にする。</summary>
    private const int Samples = 4;

    private const int GlyphRows = 7;

    private static readonly Rgb Background = new(0x5C, 0x1D, 0x4F);
    private static readonly Rgb Petal = new(0xFF, 0xFF, 0xFF);
    private static readonly Rgb SidePetal = new(0xF2, 0xB3, 0xD6);
    private static readonly Rgb Stamen = new(0xFF, 0xD5, 0x4F);
    private static readonly Rgb White = new(0xFF, 0xFF, 0xFF);

    /// <summary>
    /// 点の字形。各行の下位 <see cref="Glyph.Columns"/> ビットが左から右。
    /// <c>+</c> は <c>9+</c> を小さいバッジに収めるため、3 列の細い字形にしてある。
    /// </summary>
    private static readonly Dictionary<char, Glyph> Glyphs = new()
    {
        ['1'] = new(5, [0b00100, 0b01100, 0b00100, 0b00100, 0b00100, 0b00100, 0b01110]),
        ['2'] = new(5, [0b01110, 0b10001, 0b00001, 0b00010, 0b00100, 0b01000, 0b11111]),
        ['3'] = new(5, [0b11111, 0b00010, 0b00100, 0b00010, 0b00001, 0b10001, 0b01110]),
        ['4'] = new(5, [0b00010, 0b00110, 0b01010, 0b10010, 0b11111, 0b00010, 0b00010]),
        ['5'] = new(5, [0b11111, 0b10000, 0b11110, 0b00001, 0b00001, 0b10001, 0b01110]),
        ['6'] = new(5, [0b00110, 0b01000, 0b10000, 0b11110, 0b10001, 0b10001, 0b01110]),
        ['7'] = new(5, [0b11111, 0b00001, 0b00010, 0b00100, 0b01000, 0b01000, 0b01000]),
        ['8'] = new(5, [0b01110, 0b10001, 0b10001, 0b01110, 0b10001, 0b10001, 0b01110]),
        ['9'] = new(5, [0b01110, 0b10001, 0b10001, 0b01111, 0b00001, 0b00010, 0b01100]),
        ['+'] = new(3, [0b000, 0b000, 0b010, 0b111, 0b010, 0b000, 0b000]),
    };

    /// <summary>
    /// 一辺 <paramref name="size"/> ピクセルのアプリアイコン。長さは <c>size * size * 4</c>。
    /// 形と色は docs/specs/2027-01-01-cc-ran-icons-design.md のとおり。縁は 4×4 の点で半透明にする。
    /// </summary>
    public static byte[] AppIcon(int size)
    {
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(size);
        var scale = 100.0 / size;
        return Paint(size, (x, y) => AppIconColorAt(x * scale, y * scale));
    }

    /// <summary>
    /// トレイのアイコン。アプリアイコンの右下に、最も重い状態の色の丸いバッジと白い数字を重ねる。
    /// 件数 0 以下はアプリアイコンそのもの。
    /// </summary>
    public static byte[] TrayIcon(int size, int badgeCount, Attention? top)
    {
        if (badgeCount <= 0)
        {
            return AppIcon(size);
        }

        var b = Badge(size, badgeCount);
        var (r, g, bl) = BadgeColor(top);
        var fill = new Rgb(r, g, bl);
        var outer = b.Radius + b.RingWidth;
        var scale = 100.0 / size;

        // 下から アプリアイコン → 白い縁の円 → 色の円。点ごとに、いちばん上の部品の色を選ぶ。
        var pixels = Paint(size, (x, y) =>
            InCircle(x, y, b.CenterX, b.CenterY, b.Radius) ? fill
            : InCircle(x, y, b.CenterX, b.CenterY, outer) ? White
            : AppIconColorAt(x * scale, y * scale));

        DrawText(pixels, size, BadgeText(badgeCount), b.TextLeft, b.TextTop, DotSize(size));
        return pixels;
    }

    /// <summary>バッジの文字。1〜9 はその数字、10 以上は <c>9+</c>。</summary>
    public static string BadgeText(int badgeCount) =>
        badgeCount >= 10 ? "9+" : badgeCount.ToString(CultureInfo.InvariantCulture);

    /// <summary>バッジの色（一覧ウィンドウの明るいテーマの状態の色）。それ以外の状態は灰色。</summary>
    public static (byte R, byte G, byte B) BadgeColor(Attention? top) => top switch
    {
        Attention.NeedsPermission => (0xC6, 0x28, 0x28),
        Attention.NeedsInput => (0xBF, 0x36, 0x0C),
        Attention.Error => (0xAD, 0x14, 0x57),
        Attention.Done => (0x15, 0x65, 0xC0),
        _ => (0x61, 0x61, 0x61),
    };

    /// <summary>
    /// 一辺 <paramref name="size"/> のトレイのアイコンでの、バッジの位置と大きさ。
    /// <list type="bullet">
    /// <item>字形の 1 点は <c>size / 16</c> ピクセル（32 なら 2）。文字の左上を 1 点の倍数にそろえ、16px に縮めても 1 点がちょうど 1 ピクセルになるようにする。</item>
    /// <item>色の円は、文字の矩形の角から 1px 以上離れる最小の半径（0.5 刻み）。白い縁は 1 点の幅。</item>
    /// <item>白い縁の外側が右下の角に接するように置き、文字をそろえるために必要なら左上へずらす。文字が少ないほど円は小さく、アプリアイコンが多く見える。</item>
    /// </list>
    /// </summary>
    public static BadgeLayout Badge(int size, int badgeCount)
    {
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(size);
        var dot = DotSize(size);
        var text = BadgeText(Math.Max(badgeCount, 1));
        var width = (text.Sum(c => Glyphs[c].Columns) + (text.Length - 1)) * dot;
        var height = GlyphRows * dot;

        // 中心は整数のピクセル境界に置き、文字は中心から左右・上下に width / 2 と height / 2（端数は右・下へ）。
        var reachX = width - (width / 2);
        var reachY = height - (height / 2);
        var radius = Math.Ceiling((Math.Sqrt((reachX * reachX) + (reachY * reachY)) + 1) * 2) / 2;
        double ring = dot;
        var farthest = size - (int)Math.Ceiling(radius + ring);
        var left = AlignDown(farthest - (width / 2), dot);
        var top = AlignDown(farthest - (height / 2), dot);
        return new BadgeLayout(left + (width / 2), top + (height / 2), radius, ring, left, top, width, height);
    }

    private static int DotSize(int size) => Math.Max(1, size / 16);

    private static int AlignDown(int value, int step) => value - (((value % step) + step) % step);

    /// <summary>
    /// ピクセルを 4×4 の点に分け、点ごとに <paramref name="colorAt"/>（ピクセルの座標）の色を足して平均する。
    /// null の点は透明。結果は乗算済みアルファの BGRA。
    /// </summary>
    private static byte[] Paint(int size, Func<double, double, Rgb?> colorAt)
    {
        const int n = Samples * Samples;
        var pixels = new byte[size * size * 4];
        for (var y = 0; y < size; y++)
        {
            for (var x = 0; x < size; x++)
            {
                int b = 0, g = 0, r = 0, count = 0;
                for (var sy = 0; sy < Samples; sy++)
                {
                    for (var sx = 0; sx < Samples; sx++)
                    {
                        if (colorAt(x + ((sx + 0.5) / Samples), y + ((sy + 0.5) / Samples)) is { } c)
                        {
                            b += c.B;
                            g += c.G;
                            r += c.R;
                            count++;
                        }
                    }
                }

                var o = ((y * size) + x) * 4;
                pixels[o] = (byte)(b / n);
                pixels[o + 1] = (byte)(g / n);
                pixels[o + 2] = (byte)(r / n);
                pixels[o + 3] = (byte)(count * 255 / n);
            }
        }

        return pixels;
    }

    /// <summary>文字を、1 点 <paramref name="dot"/> ピクセルの不透明な白で、ピクセルにそろえて置く。字の間は 1 点あける。</summary>
    private static void DrawText(byte[] pixels, int size, string text, int left, int top, int dot)
    {
        var originX = left;
        foreach (var ch in text)
        {
            var glyph = Glyphs[ch];
            for (var row = 0; row < GlyphRows; row++)
            {
                for (var column = 0; column < glyph.Columns; column++)
                {
                    if ((glyph.Rows[row] & (1 << (glyph.Columns - 1 - column))) == 0)
                    {
                        continue;
                    }

                    for (var dy = 0; dy < dot; dy++)
                    {
                        for (var dx = 0; dx < dot; dx++)
                        {
                            var o = (((top + (row * dot) + dy) * size) + originX + (column * dot) + dx) * 4;
                            pixels[o] = pixels[o + 1] = pixels[o + 2] = pixels[o + 3] = 0xFF;
                        }
                    }
                }
            }

            originX += (glyph.Columns + 1) * dot;
        }
    }

    /// <summary>100×100 の座標の点を覆う、いちばん上の部品の色。どれにも入らなければ null。</summary>
    private static Rgb? AppIconColorAt(double x, double y)
    {
        if (InCircle(x, y, 50, 54, 9))
        {
            return Stamen;
        }

        foreach (var angle in (ReadOnlySpan<double>)[0, 120, 240])
        {
            if (InRotatedEllipse(x, y, 50, 28, 10, 19, angle))
            {
                return Petal;
            }
        }

        if (InRotatedEllipse(x, y, 50, 40, 7, 15, 62) || InRotatedEllipse(x, y, 50, 40, 7, 15, -62))
        {
            return SidePetal;
        }

        return InRoundedSquare(x, y, 100, 22) ? Background : null;
    }

    private static bool InCircle(double x, double y, double cx, double cy, double radius) =>
        Square(x - cx) + Square(y - cy) <= Square(radius);

    /// <summary>
    /// 中心 (cx, cy) の楕円を点 (50, 52) のまわりに <paramref name="degrees"/> 度（画面の座標で時計回り）回したものに入るか。
    /// 点のほうを逆向きに回して、回していない楕円で調べる。
    /// </summary>
    private static bool InRotatedEllipse(double x, double y, double cx, double cy, double rx, double ry, double degrees)
    {
        const double pivotX = 50, pivotY = 52;
        var t = -degrees * Math.PI / 180;
        var dx = x - pivotX;
        var dy = y - pivotY;
        var ux = pivotX + (dx * Math.Cos(t)) - (dy * Math.Sin(t));
        var uy = pivotY + (dx * Math.Sin(t)) + (dy * Math.Cos(t));
        return Square((ux - cx) / rx) + Square((uy - cy) / ry) <= 1;
    }

    /// <summary>(0, 0)〜(side, side) の、角の半径 <paramref name="radius"/> の角丸四角に入るか。</summary>
    private static bool InRoundedSquare(double x, double y, double side, double radius)
    {
        if (x < 0 || y < 0 || x > side || y > side)
        {
            return false;
        }

        var nx = Math.Clamp(x, radius, side - radius);
        var ny = Math.Clamp(y, radius, side - radius);
        return InCircle(x, y, nx, ny, radius);
    }

    private static double Square(double v) => v * v;

    private readonly record struct Rgb(byte R, byte G, byte B);

    private sealed record Glyph(int Columns, byte[] Rows);
}

/// <summary>
/// トレイのアイコンのバッジの位置と大きさ（ピクセル）。<see cref="Radius"/> は色の円の半径で、
/// 白い縁はその外側に <see cref="RingWidth"/> の幅。文字は左上 (TextLeft, TextTop) から幅 TextWidth・高さ TextHeight。
/// </summary>
public readonly record struct BadgeLayout(double CenterX, double CenterY, double Radius, double RingWidth, int TextLeft, int TextTop, int TextWidth, int TextHeight);
