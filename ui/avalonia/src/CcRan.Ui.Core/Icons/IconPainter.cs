namespace CcRan.Ui.Core.Icons;

/// <summary>
/// cc-ran-ui のアイコン（蘭）を、フォントや画像ライブラリに頼らずピクセル列として描く。
/// トレイ（実行時）と、アイコンのファイルの書き出し（生成ツール）の両方が使う。
/// ピクセルは行の順に 1 つ 4 バイト（B, G, R, A）、色は乗算済みアルファ。
/// </summary>
public static class IconPainter
{
    /// <summary>
    /// 一辺 <paramref name="size"/> ピクセルのアプリアイコン。長さは <c>size * size * 4</c>。
    /// 形と色は docs/specs/2027-01-01-cc-ran-icons-design.md のとおり。縁は 4×4 の点で半透明にする。
    /// </summary>
    public static byte[] AppIcon(int size) => throw new NotImplementedException();
}
