using System.Buffers.Binary;
using System.IO.Compression;
using System.Text;

namespace CcRan.Ui.Core.Tests.Icons;

/// <summary>テスト用の最小の PNG 読み取り。RGBA 8bit（カラータイプ 6）、インターレースなし、各行のフィルタ 0 だけ読む。</summary>
internal static class PngReader
{
    private static readonly byte[] Signature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

    public static bool HasSignature(ReadOnlySpan<byte> data) => data.Length >= 8 && data[..8].SequenceEqual(Signature);

    /// <summary>IHDR の幅（署名 8 + 長さ 4 + 種類 4 の後ろ）。</summary>
    public static int Width(ReadOnlySpan<byte> png) => BinaryPrimitives.ReadInt32BigEndian(png[16..]);

    public static (int Width, int Height, byte[] Rgba) Read(byte[] png)
    {
        Assert.True(HasSignature(png), "PNG の署名がありません");
        int width = 0, height = 0;
        using var idat = new MemoryStream();
        var offset = 8;
        while (offset < png.Length)
        {
            var length = BinaryPrimitives.ReadInt32BigEndian(png.AsSpan(offset));
            var type = Encoding.ASCII.GetString(png, offset + 4, 4);
            var data = png.AsSpan(offset + 8, length);
            switch (type)
            {
                case "IHDR":
                    width = BinaryPrimitives.ReadInt32BigEndian(data);
                    height = BinaryPrimitives.ReadInt32BigEndian(data[4..]);
                    Assert.Equal((byte)8, data[8]);  // ビット深度
                    Assert.Equal((byte)6, data[9]);  // RGBA
                    Assert.Equal((byte)0, data[12]); // インターレースなし
                    break;
                case "IDAT":
                    idat.Write(data);
                    break;
                case "IEND":
                    offset = png.Length;
                    continue;
            }

            offset += 12 + length;
        }

        idat.Position = 0;
        using var zlib = new ZLibStream(idat, CompressionMode.Decompress);
        using var raw = new MemoryStream();
        zlib.CopyTo(raw);
        var bytes = raw.ToArray();
        var stride = width * 4;
        Assert.Equal(height * (stride + 1), bytes.Length);

        var rgba = new byte[height * stride];
        for (var y = 0; y < height; y++)
        {
            Assert.Equal((byte)0, bytes[y * (stride + 1)]); // フィルタ 0
            Array.Copy(bytes, (y * (stride + 1)) + 1, rgba, y * stride, stride);
        }

        return (width, height, rgba);
    }
}
