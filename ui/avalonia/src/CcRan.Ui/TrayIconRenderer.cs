using Avalonia.Media.Imaging;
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

    /// <summary>BGRA（1 ピクセル 4 バイト、行の順）のピクセル列。長さは 32×32×4。</summary>
    public static byte[] RenderPixels(int badgeCount, Attention? top) => throw new NotImplementedException();

    /// <summary><see cref="RenderPixels"/> を 32×32 の画像にしたもの。</summary>
    public static WriteableBitmap Render(int badgeCount, Attention? top) => throw new NotImplementedException();
}
