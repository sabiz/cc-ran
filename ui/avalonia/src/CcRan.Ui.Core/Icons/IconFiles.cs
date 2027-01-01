using System.Buffers.Binary;
using System.Text;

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
    public static byte[] Ico()
    {
        const int headerLength = 6;
        const int entryLength = 16;
        var pngs = IcoSizes.Select(size => PngEncoder.Encode(IconPainter.AppIcon(size), size)).ToList();

        using var output = new MemoryStream();
        Span<byte> header = stackalloc byte[headerLength];
        BinaryPrimitives.WriteUInt16LittleEndian(header, 0);          // 予約
        BinaryPrimitives.WriteUInt16LittleEndian(header[2..], 1);     // 種類：アイコン
        BinaryPrimitives.WriteUInt16LittleEndian(header[4..], (ushort)pngs.Count);
        output.Write(header);

        var offset = headerLength + (entryLength * pngs.Count);
        Span<byte> entry = stackalloc byte[entryLength];
        for (var i = 0; i < pngs.Count; i++)
        {
            entry.Clear();
            var side = (byte)(IcoSizes[i] >= 256 ? 0 : IcoSizes[i]); // 256 は 0 と書く
            entry[0] = side;
            entry[1] = side;
            // 色数 0、予約 0
            BinaryPrimitives.WriteUInt16LittleEndian(entry[4..], 1);  // プレーン
            BinaryPrimitives.WriteUInt16LittleEndian(entry[6..], 32); // ビット数
            BinaryPrimitives.WriteInt32LittleEndian(entry[8..], pngs[i].Length);
            BinaryPrimitives.WriteInt32LittleEndian(entry[12..], offset);
            output.Write(entry);
            offset += pngs[i].Length;
        }

        foreach (var png in pngs)
        {
            output.Write(png);
        }

        return output.ToArray();
    }

    /// <summary>先頭 "icns" と全体の長さ → 各項目（種類 + 長さ + PNG）の .icns。長さはビッグエンディアン。</summary>
    public static byte[] Icns()
    {
        // 同じ大きさの PNG は一度だけ作る（32・64・256・512 は 2 つの項目で同じ絵）。
        var pngs = IcnsEntries.Select(e => e.Size).Distinct()
            .ToDictionary(size => size, size => PngEncoder.Encode(IconPainter.AppIcon(size), size));

        using var body = new MemoryStream();
        Span<byte> length = stackalloc byte[4];
        foreach (var (type, size) in IcnsEntries)
        {
            body.Write(Encoding.ASCII.GetBytes(type));
            BinaryPrimitives.WriteInt32BigEndian(length, 8 + pngs[size].Length);
            body.Write(length);
            body.Write(pngs[size]);
        }

        using var output = new MemoryStream();
        output.Write("icns"u8);
        BinaryPrimitives.WriteInt32BigEndian(length, 8 + (int)body.Length);
        output.Write(length);
        body.Position = 0;
        body.CopyTo(output);
        return output.ToArray();
    }
}
