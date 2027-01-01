using System.Buffers.Binary;
using System.Text;
using CcRan.Ui.Core.Icons;

namespace CcRan.Ui.Core.Tests.Icons;

public sealed class IconFilesTests
{
    private const string Regenerate = "アイコンのファイルが今の描画と違います。ui/avalonia で `dotnet run --project tools/CcRan.IconGen` を実行して書き出し直してください。";

    [Fact]
    public void Png_keeps_the_pixels()
    {
        var premultiplied = IconPainter.AppIcon(32);
        var (w, h, rgba) = PngReader.Read(PngEncoder.Encode(premultiplied, 32));
        Assert.Equal((32, 32), (w, h));
        Assert.Equal(PngEncoder.ToStraightRgba(premultiplied), rgba);
    }

    [Fact]
    public void Ico_holds_every_size() =>
        Assert.Equal(IconFiles.IcoSizes, IcoEntries(IconFiles.Ico()).Select(e => e.Size));

    [Fact]
    public void Icns_holds_every_entry() =>
        Assert.Equal(IconFiles.IcnsEntries, IcnsEntries(IconFiles.Icns()).Select(e => (e.Type, e.Size)));

    [Fact]
    public void Committed_icons_match_the_painter()
    {
        var root = Path.Combine(Contract.ContractPaths.Root, "ui", "avalonia");
        var ico = File.ReadAllBytes(Path.Combine(root, "src", "CcRan.Ui", "Assets", "cc-ran-ui.ico"));
        var icns = File.ReadAllBytes(Path.Combine(root, "packaging", "macos", "cc-ran-ui.icns"));

        Assert.True(IconFiles.IcoSizes.SequenceEqual(IcoEntries(ico).Select(e => e.Size)), Regenerate);
        Assert.True(IconFiles.IcnsEntries.SequenceEqual(IcnsEntries(icns).Select(e => (e.Type, e.Size))), Regenerate);
        foreach (var (size, png) in IcoEntries(ico).Concat(IcnsEntries(icns).Select(e => (e.Size, e.Png))))
        {
            Assert.True(PngEncoder.ToStraightRgba(IconPainter.AppIcon(size)).SequenceEqual(PngReader.Read(png).Rgba), $"{size}px：{Regenerate}");
        }
    }

    /// <summary>.ico の項目（大きさと PNG）。ヘッダー 6 バイト（0, 1, 枚数）と 16 バイトずつの目録を読む。幅 0 は 256。</summary>
    private static List<(int Size, byte[] Png)> IcoEntries(byte[] ico)
    {
        Assert.Equal(0, BinaryPrimitives.ReadUInt16LittleEndian(ico));       // 予約
        Assert.Equal(1, BinaryPrimitives.ReadUInt16LittleEndian(ico.AsSpan(2))); // 種類：アイコン
        var count = BinaryPrimitives.ReadUInt16LittleEndian(ico.AsSpan(4));
        var entries = new List<(int Size, byte[] Png)>();
        for (var i = 0; i < count; i++)
        {
            var e = ico.AsSpan(6 + (i * 16), 16);
            var width = e[0] == 0 ? 256 : e[0];
            var height = e[1] == 0 ? 256 : e[1];
            Assert.Equal(width, height);
            Assert.Equal(1, BinaryPrimitives.ReadUInt16LittleEndian(e[4..]));  // プレーン
            Assert.Equal(32, BinaryPrimitives.ReadUInt16LittleEndian(e[6..])); // ビット数
            var length = BinaryPrimitives.ReadInt32LittleEndian(e[8..]);
            var offset = BinaryPrimitives.ReadInt32LittleEndian(e[12..]);
            var png = ico.AsSpan(offset, length).ToArray();
            Assert.True(PngReader.HasSignature(png), $"{width}px の項目が PNG ではありません");
            Assert.Equal(width, PngReader.Width(png));
            entries.Add((width, png));
        }

        return entries;
    }

    /// <summary>.icns の項目。先頭 "icns" と全体の長さ（ビッグエンディアン）を確かめ、種類 4 文字 + 長さ 4 バイトの項目を順に読む。大きさは PNG の IHDR の幅。</summary>
    private static List<(string Type, int Size, byte[] Png)> IcnsEntries(byte[] icns)
    {
        Assert.Equal("icns", Encoding.ASCII.GetString(icns, 0, 4));
        Assert.Equal(icns.Length, BinaryPrimitives.ReadInt32BigEndian(icns.AsSpan(4)));
        var entries = new List<(string Type, int Size, byte[] Png)>();
        var offset = 8;
        while (offset < icns.Length)
        {
            var type = Encoding.ASCII.GetString(icns, offset, 4);
            var length = BinaryPrimitives.ReadInt32BigEndian(icns.AsSpan(offset + 4));
            var png = icns.AsSpan(offset + 8, length - 8).ToArray();
            Assert.True(PngReader.HasSignature(png), $"{type} が PNG ではありません");
            entries.Add((type, PngReader.Width(png), png));
            offset += length;
        }

        return entries;
    }
}
