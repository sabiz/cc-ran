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

    private static readonly Rgb Background = new(0x5C, 0x1D, 0x4F);
    private static readonly Rgb Petal = new(0xFF, 0xFF, 0xFF);
    private static readonly Rgb SidePetal = new(0xF2, 0xB3, 0xD6);
    private static readonly Rgb Stamen = new(0xFF, 0xD5, 0x4F);

    /// <summary>
    /// 一辺 <paramref name="size"/> ピクセルのアプリアイコン。長さは <c>size * size * 4</c>。
    /// 形と色は docs/specs/2027-01-01-cc-ran-icons-design.md のとおり。縁は 4×4 の点で半透明にする。
    /// </summary>
    public static byte[] AppIcon(int size)
    {
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(size);
        var pixels = new byte[size * size * 4];
        var scale = 100.0 / size;
        for (var y = 0; y < size; y++)
        {
            for (var x = 0; x < size; x++)
            {
                int b = 0, g = 0, r = 0, count = 0;
                for (var sy = 0; sy < Samples; sy++)
                {
                    for (var sx = 0; sx < Samples; sx++)
                    {
                        var px = (x + ((sx + 0.5) / Samples)) * scale;
                        var py = (y + ((sy + 0.5) / Samples)) * scale;
                        if (AppIconColorAt(px, py) is { } c)
                        {
                            b += c.B;
                            g += c.G;
                            r += c.R;
                            count++;
                        }
                    }
                }

                const int n = Samples * Samples;
                var o = ((y * size) + x) * 4;
                pixels[o] = (byte)(b / n);
                pixels[o + 1] = (byte)(g / n);
                pixels[o + 2] = (byte)(r / n);
                pixels[o + 3] = (byte)(count * 255 / n);
            }
        }

        return pixels;
    }

    /// <summary>
    /// トレイのアイコン。アプリアイコンの右下に、最も重い状態の色の丸いバッジと白い数字を重ねる。
    /// 件数 0 以下はアプリアイコンそのもの。
    /// </summary>
    public static byte[] TrayIcon(int size, int badgeCount, Attention? top) => throw new NotImplementedException();

    /// <summary>バッジの文字。1〜9 はその数字、10 以上は <c>9+</c>。</summary>
    public static string BadgeText(int badgeCount) => throw new NotImplementedException();

    /// <summary>バッジの色（一覧ウィンドウの明るいテーマの状態の色）。それ以外の状態は灰色。</summary>
    public static (byte R, byte G, byte B) BadgeColor(Attention? top) => throw new NotImplementedException();

    /// <summary>一辺 <paramref name="size"/> のトレイのアイコンでの、バッジの位置と大きさ。</summary>
    public static BadgeLayout Badge(int size, int badgeCount) => throw new NotImplementedException();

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
}

/// <summary>
/// トレイのアイコンのバッジの位置と大きさ（ピクセル）。<see cref="Radius"/> は色の円の半径で、
/// 白い縁はその外側に <see cref="RingWidth"/> の幅。文字は左上 (TextLeft, TextTop) から幅 TextWidth・高さ TextHeight。
/// </summary>
public readonly record struct BadgeLayout(double CenterX, double CenterY, double Radius, double RingWidth, int TextLeft, int TextTop, int TextWidth, int TextHeight);
