namespace CcRan.Ui.Core.Icons;

/// <summary><see cref="IconPainter"/> のピクセル列を PNG（RGBA 8bit、カラータイプ 6）にする。</summary>
public static class PngEncoder
{
    /// <summary>
    /// 一辺 <paramref name="size"/> の乗算済みアルファの BGRA を PNG にする。各行のフィルタは 0、IDAT は zlib で圧縮。
    /// 画素は <see cref="ToStraightRgba"/> と同じ。
    /// </summary>
    public static byte[] Encode(byte[] premultipliedBgra, int size) => throw new NotImplementedException();

    /// <summary>乗算を戻した RGBA。A が 0 なら 0, 0, 0, 0。それ以外は各色を round(c × 255 ÷ A)。</summary>
    public static byte[] ToStraightRgba(byte[] premultipliedBgra) => throw new NotImplementedException();
}
