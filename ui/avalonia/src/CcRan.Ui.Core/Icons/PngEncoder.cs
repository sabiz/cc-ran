using System.Buffers.Binary;
using System.IO.Compression;
using System.Text;

namespace CcRan.Ui.Core.Icons;

/// <summary><see cref="IconPainter"/> のピクセル列を PNG（RGBA 8bit、カラータイプ 6）にする。</summary>
public static class PngEncoder
{
    private static readonly byte[] Signature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

    /// <summary>CRC-32（多項式 0xEDB88320）の表。標準ライブラリに CRC32 がないため自前で持つ。</summary>
    private static readonly uint[] CrcTable = BuildCrcTable();

    /// <summary>
    /// 一辺 <paramref name="size"/> の乗算済みアルファの BGRA を PNG にする。各行のフィルタは 0、IDAT は zlib で圧縮。
    /// 画素は <see cref="ToStraightRgba"/> と同じ。
    /// </summary>
    public static byte[] Encode(byte[] premultipliedBgra, int size)
    {
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(size);
        ArgumentOutOfRangeException.ThrowIfNotEqual(premultipliedBgra.Length, size * size * 4);
        var rgba = ToStraightRgba(premultipliedBgra);
        var stride = size * 4;

        using var compressed = new MemoryStream();
        using (var zlib = new ZLibStream(compressed, CompressionLevel.SmallestSize, leaveOpen: true))
        {
            for (var y = 0; y < size; y++)
            {
                zlib.WriteByte(0); // フィルタなし
                zlib.Write(rgba, y * stride, stride);
            }
        }

        var header = new byte[13];
        BinaryPrimitives.WriteInt32BigEndian(header, size);
        BinaryPrimitives.WriteInt32BigEndian(header.AsSpan(4), size);
        header[8] = 8;  // ビット深度
        header[9] = 6;  // RGBA
        // 圧縮方式 0、フィルタ方式 0、インターレースなし 0

        using var png = new MemoryStream();
        png.Write(Signature);
        WriteChunk(png, "IHDR", header);
        WriteChunk(png, "IDAT", compressed.ToArray());
        WriteChunk(png, "IEND", []);
        return png.ToArray();
    }

    /// <summary>乗算を戻した RGBA。A が 0 なら 0, 0, 0, 0。それ以外は各色を round(c × 255 ÷ A)。</summary>
    public static byte[] ToStraightRgba(byte[] premultipliedBgra)
    {
        var rgba = new byte[premultipliedBgra.Length];
        for (var i = 0; i + 3 < premultipliedBgra.Length; i += 4)
        {
            var a = premultipliedBgra[i + 3];
            if (a == 0)
            {
                continue;
            }

            rgba[i] = Unpremultiply(premultipliedBgra[i + 2], a);
            rgba[i + 1] = Unpremultiply(premultipliedBgra[i + 1], a);
            rgba[i + 2] = Unpremultiply(premultipliedBgra[i], a);
            rgba[i + 3] = a;
        }

        return rgba;
    }

    private static byte Unpremultiply(byte c, byte a) => (byte)Math.Min(255, ((c * 255) + (a / 2)) / a);

    /// <summary>長さ（ビッグエンディアン）→ 種類 → データ → 種類とデータの CRC-32。</summary>
    private static void WriteChunk(Stream output, string type, byte[] data)
    {
        Span<byte> word = stackalloc byte[4];
        BinaryPrimitives.WriteInt32BigEndian(word, data.Length);
        output.Write(word);

        var typeBytes = Encoding.ASCII.GetBytes(type);
        output.Write(typeBytes);
        output.Write(data);

        var crc = Crc32(0xFFFFFFFFu, typeBytes);
        crc = Crc32(crc, data) ^ 0xFFFFFFFFu;
        BinaryPrimitives.WriteUInt32BigEndian(word, crc);
        output.Write(word);
    }

    private static uint Crc32(uint crc, ReadOnlySpan<byte> data)
    {
        foreach (var b in data)
        {
            crc = CrcTable[(crc ^ b) & 0xFF] ^ (crc >> 8);
        }

        return crc;
    }

    private static uint[] BuildCrcTable()
    {
        var table = new uint[256];
        for (uint n = 0; n < 256; n++)
        {
            var c = n;
            for (var k = 0; k < 8; k++)
            {
                c = (c & 1) != 0 ? 0xEDB88320u ^ (c >> 1) : c >> 1;
            }

            table[n] = c;
        }

        return table;
    }
}
