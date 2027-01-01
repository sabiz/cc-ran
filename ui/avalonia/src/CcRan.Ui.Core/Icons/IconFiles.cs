namespace CcRan.Ui.Core.Icons;

/// <summary>アプリアイコンを、Windows の .ico と macOS の .icns にする（中身はどちらも PNG）。</summary>
public static class IconFiles
{
    /// <summary>.ico に入れる大きさ。</summary>
    public static IReadOnlyList<int> IcoSizes { get; } = [16, 24, 32, 48, 64, 128, 256];

    /// <summary>.icns に入れる項目（種類と大きさ）。</summary>
    public static IReadOnlyList<(string Type, int Size)> IcnsEntries { get; } =
    [
        ("icp4", 16), ("icp5", 32), ("icp6", 64), ("ic07", 128), ("ic08", 256), ("ic09", 512), ("ic10", 1024),
        ("ic11", 32), ("ic12", 64), ("ic13", 256), ("ic14", 512),
    ];

    /// <summary>ヘッダー → 目録 → PNG の順の .ico。</summary>
    public static byte[] Ico() => throw new NotImplementedException();

    /// <summary>先頭 "icns" と全体の長さ → 各項目（種類 + 長さ + PNG）の .icns。長さはビッグエンディアン。</summary>
    public static byte[] Icns() => throw new NotImplementedException();
}
