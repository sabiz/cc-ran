using System.Runtime.InteropServices;
using Avalonia;
using Avalonia.Media.Imaging;
using Avalonia.Platform;
using CcRan.Ui.Core;
using CcRan.Ui.Core.Icons;

namespace CcRan.Ui;

/// <summary>
/// トレイのアイコン（spec §7.1、docs/specs/2027-01-01-cc-ran-icons-design.md）。
/// 絵は <see cref="IconPainter.TrayIcon"/> が描く（件数 0 はアプリアイコン、1 以上は右下に状態の色のバッジ）。
/// ここでは、それを 32×32 の乗算済みアルファ（<see cref="AlphaFormat.Premul"/>）の画像にするだけ。
/// </summary>
public static class TrayIconRenderer
{
    public const int Size = 32;

    /// <summary>乗算済みアルファの BGRA（1 ピクセル 4 バイト、行の順）のピクセル列。長さは 32×32×4。</summary>
    public static byte[] RenderPixels(int badgeCount, Attention? top) => IconPainter.TrayIcon(Size, badgeCount, top);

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
}
