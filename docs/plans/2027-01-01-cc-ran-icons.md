# cc-ran-ui アプリアイコンとトレイのアイコン 実装計画

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans。各ステップに担当（**[Claude]** / **[User]**）を付けてある。**[User]** のステップでは必ず止まり、完了の連絡を受けてから再開する。GREEN を Claude に任された場合は、その範囲だけ **[User]** の実装を Claude が行う。

**Goal:** 蘭のアプリアイコンを作り、exe・一覧ウィンドウ・macOS の `.app` に付け、トレイを「アプリアイコン＋状態の色の数字バッジ」にする。

**Architecture:**
- 絵はすべて `CcRan.Ui.Core` の `Icons/IconPainter` が、乗算済みアルファの BGRA のピクセル列として描く（Avalonia に依存しない）。トレイ（実行時）と、アイコンのファイルの書き出し（生成ツール）の両方がこれを使う。
- `.ico` と `.icns` は `Icons/IconFiles` が PNG を束ねて作る。生成ツール `tools/CcRan.IconGen` が書き出し、出力はリポジトリに置く。テストが「置いてあるファイル＝今の描画」を確かめる。
- `CcRan.Ui` の `TrayIconRenderer` は `IconPainter` の結果を 32×32 の画像にするだけになる。

**Tech Stack:** .NET 10、Avalonia 12.1.5、xUnit v3、Avalonia.Headless.XUnit。PNG の圧縮は `System.IO.Compression.ZLibStream`。

**Spec:** `docs/specs/2027-01-01-cc-ran-icons-design.md`（この計画の元）、`docs/specs/2026-11-05-cc-ran-design.md` §7.1

**ブランチ：** `cc-ran-02-ui` のまま。Plan 02 Task 8 の Step 3（push と CI の確認）の前に行う。

## Global Constraints

- パッケージを足さない。Native AOT と `TreatWarningsAsErrors` のまま通す。`CcRan.Ui.Core` から Avalonia を参照しない。
- アプリアイコンの色：背景 `#5C1D4F`、花びら `#FFFFFF`、脇の花びら `#F2B3D6`、花芯 `#FFD54F`。
- 形（100×100 の座標）：背景は角の半径 22 の角丸四角（全面）。花びら 3 枚は中心 (50, 28)・横半径 10・縦半径 19 の楕円を点 (50, 52) のまわりに 0°・120°・240° 回したもの。脇の花びら 2 枚は中心 (50, 40)・横半径 7・縦半径 15 の楕円を点 (50, 52) のまわりに +62°・−62° 回したもの。花芯は中心 (50, 54)・半径 9 の円。重なりの順は下から背景、脇の花びら、花びら、花芯。角度は画面の座標（y が下向き）で時計回り。
- バッジの色（一覧ウィンドウの明るいテーマの状態の色）：承認待ち `#C62828`、入力待ち `#BF360C`、エラー `#AD1457`、完了 `#1565C0`。それ以外（`Working`、`Unknown`、null）は `#616161`。数字は白。バッジは白い縁で囲む。
- 件数 0 以下はバッジなし（アプリアイコンそのもの）。10 以上は `9+`。
- ピクセルは乗算済みアルファ。縁は 1 ピクセルを 4×4 に分けて塗る割合で半透明にする。数字は今の 5×7 の点の字形で描く（フォントに頼らない）。
- トレイの画像は 32×32（今のまま）。
- `.ico` の大きさ：16、24、32、48、64、128、256。`.icns` の項目：`icp4` 16、`icp5` 32、`icp6` 64、`ic07` 128、`ic08` 256、`ic09` 512、`ic10` 1024、`ic11` 32、`ic12` 64、`ic13` 256、`ic14` 512。どちらも中身は PNG。
- 置き場所：`.ico` は `ui/avalonia/src/CcRan.Ui/Assets/cc-ran-ui.ico`、`.icns` は `ui/avalonia/packaging/macos/cc-ran-ui.icns`。

## Review Focus

spec が前提にしているのに、見落としやすい条件。テストは担当のタスクに入れてある。

1. **Windows の 100% 表示**：32px の画像が 16px に縮められても、バッジの数字が読める（Task 2 `Badge_text_is_tall_enough_to_read_at_half_size`）。
2. **エラーのバッジと赤紫の背景**：近い色どうしでも、白い縁で分かれている（Task 2 `Badge_has_a_white_ring_toward_the_icon`）。
3. **想定外の状態**：件数があるのに最も重い状態が `Working`・`Unknown`・null でも、落ちずに灰色のバッジになる（Task 2 `Badge_colors_match_the_list`）。
4. **負の件数ととても大きい件数**：負はバッジなし、`int.MaxValue` は `9+`（Task 2 `Badge_text_is_the_count_up_to_9_then_9_plus`、`Negative_count_is_the_app_icon`）。
5. **描き方を変えたのに、置いてあるアイコンのファイルが古いまま**：テストが失敗して、書き出し直しを促す（Task 3 `Committed_icons_match_the_painter`）。

## 進め方（すべてのタスクで共通）

1. **[Claude]** テストとスケルトン（`throw new NotImplementedException()`）を書く。
2. **[Claude]** `cd ui/avalonia; dotnet test` で、コンパイルが通り、新しいテストが `NotImplementedException` か期待値の不一致で失敗することを確かめて、`test(RED): ...` でコミットする。
3. **[User]** スケルトンの中身を実装する。
4. **[Claude]** `dotnet test` を実行して確かめ、`feat(ui): ...` でコミットする。
- ユーザーの cc-ran-ui が `bin/` を使っているときは、`dotnet test --artifacts-path <リポジトリ内のフォルダ>` で流す（契約のテストがリポジトリのルートを探すため、リポジトリの中に置く）。
- Task 4 は設定とパッケージングだけなので、全部 **[Claude]**（Plan 02 Task 8 と同じ扱い）。

---

### Task 1: アプリアイコンを描く

**Files:**
- Create: `ui/avalonia/src/CcRan.Ui.Core/Icons/IconPainter.cs`
- Test: `ui/avalonia/tests/CcRan.Ui.Core.Tests/Icons/IconPainterTests.cs`

**Interfaces:**
- Produces: `public static class IconPainter`（namespace `CcRan.Ui.Core.Icons`）に `public static byte[] AppIcon(int size)`。長さ `size * size * 4`、行の順、1 ピクセル B, G, R, A の乗算済みアルファ。

- [ ] **Step 1 [Claude]: テストを書く**

```csharp
namespace CcRan.Ui.Core.Tests.Icons;

public sealed class IconPainterTests
{
    internal static (byte R, byte G, byte B, byte A) Px(byte[] p, int size, int x, int y)
    {
        var o = ((y * size) + x) * 4;
        return (p[o + 2], p[o + 1], p[o], p[o + 3]);
    }

    private static (byte R, byte G, byte B, byte A) At(int size, double fx, double fy) =>
        Px(IconPainter.AppIcon(size), size, (int)(fx * size), (int)(fy * size));

    [Theory]
    [InlineData(16)]
    [InlineData(32)]
    [InlineData(256)]
    public void App_icon_has_one_pixel_per_four_bytes(int size) =>
        Assert.Equal(size * size * 4, IconPainter.AppIcon(size).Length);

    [Theory]
    [InlineData(32)]
    [InlineData(256)]
    public void App_icon_corners_are_transparent(int size)
    {
        var p = IconPainter.AppIcon(size);
        Assert.Equal(0, Px(p, size, 0, 0).A);
        Assert.Equal(0, Px(p, size, size - 1, 0).A);
        Assert.Equal(0, Px(p, size, 0, size - 1).A);
        Assert.Equal(0, Px(p, size, size - 1, size - 1).A);
    }

    [Fact]
    public void App_icon_parts_have_their_colors()
    {
        Assert.Equal((0x5C, 0x1D, 0x4F, 0xFF), At(256, 0.10, 0.50)); // 背景
        Assert.Equal((0xFF, 0xFF, 0xFF, 0xFF), At(256, 0.50, 0.20)); // 上の花びら
        Assert.Equal((0xF2, 0xB3, 0xD6, 0xFF), At(256, 0.69, 0.42)); // 右の脇の花びら
        Assert.Equal((0xFF, 0xD5, 0x4F, 0xFF), At(256, 0.50, 0.54)); // 花芯
    }

    [Theory]
    [InlineData(32)]
    [InlineData(256)]
    public void App_icon_edges_are_anti_aliased(int size)
    {
        var p = IconPainter.AppIcon(size);
        var partial = Enumerable.Range(0, size * size).Count(i => p[(i * 4) + 3] is > 0 and < 255);
        Assert.True(partial > 0, "半透明の縁がありません");
    }

    [Fact]
    public void App_icon_is_premultiplied()
    {
        var p = IconPainter.AppIcon(64);
        for (var i = 0; i < p.Length; i += 4)
        {
            Assert.True(p[i] <= p[i + 3] && p[i + 1] <= p[i + 3] && p[i + 2] <= p[i + 3], $"ピクセル {i / 4} が乗算済みではありません");
        }
    }
}
```

- [ ] **Step 2 [Claude]: スケルトンを置き、失敗を確かめる**

Run: `cd ui/avalonia; dotnet test tests/CcRan.Ui.Core.Tests`
Expected: 新しいテストが `NotImplementedException` で失敗する。ほかは合格。`test(RED): app icon painter` でコミット。

- [ ] **Step 3 [User]: `IconPainter.AppIcon(int size)` を実装する**

描き方（形と色は Global Constraints）：各ピクセルを 4×4 の点に分け、点ごとに「その点を含むいちばん上の部品の色」を選ぶ（どれにも入らなければ透明）。16 点の色を足して 16 で割ったものが乗算済みの B, G, R、入った点の数 ×255÷16 が A。座標は 100×100 を `size / 100` 倍する。回した楕円の内外は、点を逆向きに回してから楕円の式で判定する。

- [ ] **Step 4 [Claude]: 合格を確かめてコミット**

Run: `cd ui/avalonia; dotnet test`
Expected: すべて合格。`feat(ui): orchid app icon painter` でコミット。

---

### Task 2: トレイのアイコンを「アプリアイコン＋バッジ」にする

**Files:**
- Modify: `ui/avalonia/src/CcRan.Ui.Core/Icons/IconPainter.cs`
- Modify: `ui/avalonia/src/CcRan.Ui/TrayIconRenderer.cs`（円と字形の描画を消し、`IconPainter.TrayIcon(Size, …)` を画像にするだけにする。字形の表は `IconPainter` へ移す）
- Test: `ui/avalonia/tests/CcRan.Ui.Core.Tests/Icons/TrayIconPainterTests.cs`
- Modify: `ui/avalonia/tests/CcRan.Ui.Tests/TrayTests.cs`（`TrayIconRendererTests` から `Zero_is_a_ring_with_a_transparent_center`、`Digits_stay_inside_the_circle`、`Digits_are_tall_enough` を消す。ピクセルの形は Core のテストへ移る。残りはそのまま）

**Interfaces:**
- Consumes: `IconPainter.AppIcon(int size)`（Task 1）
- Produces（すべて `IconPainter`）：
  - `public static byte[] TrayIcon(int size, int badgeCount, Attention? top)`：件数 0 以下は `AppIcon(size)` と同じ。
  - `public static string BadgeText(int badgeCount)`：`"1"`〜`"9"`、10 以上は `"9+"`。
  - `public static (byte R, byte G, byte B) BadgeColor(Attention? top)`
  - `public static BadgeLayout Badge(int size, int badgeCount)`
  - `public readonly record struct BadgeLayout(double CenterX, double CenterY, double Radius, double RingWidth, int TextLeft, int TextTop, int TextWidth, int TextHeight)`：`Radius` は色の円の半径、白い縁はその外側に `RingWidth` の幅。文字の矩形はピクセル単位。
  - `TrayIconRenderer.RenderPixels(int, Attention?)` と `Render(int, Attention?)` の形は今のまま（中身が `IconPainter.TrayIcon(32, …)` になる）。

- [ ] **Step 1 [Claude]: テストを書く**

```csharp
namespace CcRan.Ui.Core.Tests.Icons;

public sealed class TrayIconPainterTests
{
    private const int Size = 32;
    private static readonly int[] Counts = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10];

    [Theory]
    [InlineData(1, "1")]
    [InlineData(9, "9")]
    [InlineData(10, "9+")]
    [InlineData(1234, "9+")]
    [InlineData(int.MaxValue, "9+")]
    public void Badge_text_is_the_count_up_to_9_then_9_plus(int count, string text) =>
        Assert.Equal(text, IconPainter.BadgeText(count));

    [Theory]
    [InlineData(Attention.NeedsPermission, 0xC6, 0x28, 0x28)]
    [InlineData(Attention.NeedsInput, 0xBF, 0x36, 0x0C)]
    [InlineData(Attention.Error, 0xAD, 0x14, 0x57)]
    [InlineData(Attention.Done, 0x15, 0x65, 0xC0)]
    [InlineData(Attention.Working, 0x61, 0x61, 0x61)]
    [InlineData(Attention.Unknown, 0x61, 0x61, 0x61)]
    [InlineData(null, 0x61, 0x61, 0x61)]
    public void Badge_colors_match_the_list(Attention? top, byte r, byte g, byte b) =>
        Assert.Equal((r, g, b), IconPainter.BadgeColor(top));

    [Theory]
    [InlineData(Attention.NeedsPermission)]
    [InlineData(Attention.NeedsInput)]
    [InlineData(Attention.Error)]
    [InlineData(Attention.Done)]
    [InlineData(null)]
    public void Badge_colors_keep_white_text_readable(Attention? top)
    {
        var (r, g, b) = IconPainter.BadgeColor(top);
        static double Lin(byte c) { var s = c / 255.0; return s <= 0.03928 ? s / 12.92 : Math.Pow((s + 0.055) / 1.055, 2.4); }
        var luminance = (0.2126 * Lin(r)) + (0.7152 * Lin(g)) + (0.0722 * Lin(b));
        Assert.True(1.05 / (luminance + 0.05) >= 4.5, $"{top} の白い数字のコントラストが 4.5 未満です");
    }

    [Fact]
    public void Zero_is_the_app_icon() =>
        Assert.Equal(IconPainter.AppIcon(Size), IconPainter.TrayIcon(Size, 0, null));

    [Fact]
    public void Negative_count_is_the_app_icon() =>
        Assert.Equal(IconPainter.AppIcon(Size), IconPainter.TrayIcon(Size, -3, Attention.Done));

    [Theory]
    [InlineData(1)]
    [InlineData(10)]
    public void Badge_fits_in_the_icon(int count)
    {
        var b = IconPainter.Badge(Size, count);
        Assert.True(b.CenterX + b.Radius + b.RingWidth <= Size && b.CenterY + b.Radius + b.RingWidth <= Size, "バッジがはみ出しています");
        Assert.True(b.RingWidth >= 2, "白い縁が細すぎます（2px 以上）");
    }

    [Fact]
    public void Badge_text_fits_inside_the_circle()
    {
        foreach (var count in Counts)
        {
            var b = IconPainter.Badge(Size, count);
            foreach (var (x, y) in new[] { (b.TextLeft, b.TextTop), (b.TextLeft + b.TextWidth, b.TextTop), (b.TextLeft, b.TextTop + b.TextHeight), (b.TextLeft + b.TextWidth, b.TextTop + b.TextHeight) })
            {
                // 円の縁の半透明の帯（幅 1px）に文字がかからないよう、1px 内側に収める。
                Assert.True(Math.Sqrt(Math.Pow(x - b.CenterX, 2) + Math.Pow(y - b.CenterY, 2)) <= b.Radius - 1, $"{count} の文字が円からはみ出しています");
            }
        }
    }

    [Fact]
    public void Badge_text_is_tall_enough_to_read_at_half_size() =>
        Assert.All(Counts, count => Assert.True(IconPainter.Badge(Size, count).TextHeight >= 14, $"{count} の文字が低すぎます（16px で読めません）"));

    [Theory]
    [InlineData(1, 0.5)]
    [InlineData(10, 0.3)]
    public void App_icon_stays_mostly_visible(int count, double share)
    {
        var app = IconPainter.AppIcon(Size);
        var tray = IconPainter.TrayIcon(Size, count, Attention.Done);
        var same = Enumerable.Range(0, Size * Size).Count(i => app.AsSpan(i * 4, 4).SequenceEqual(tray.AsSpan(i * 4, 4)));
        Assert.True(same >= share * Size * Size, $"{count} 件でアプリアイコンが {same} / {Size * Size} ピクセルしか残っていません");
    }

    [Theory]
    [InlineData(1, Attention.NeedsPermission)]
    [InlineData(3, Attention.Error)]
    [InlineData(10, Attention.Done)]
    public void Badge_is_filled_with_the_state_color(int count, Attention top)
    {
        var b = IconPainter.Badge(Size, count);
        var p = IconPainter.TrayIcon(Size, count, top);
        var inside = new List<(byte, byte, byte, byte)>();
        for (var y = 0; y < Size; y++)
        {
            for (var x = 0; x < Size; x++)
            {
                var inText = x >= b.TextLeft && x < b.TextLeft + b.TextWidth && y >= b.TextTop && y < b.TextTop + b.TextHeight;
                var d = Math.Sqrt(Math.Pow(x + 0.5 - b.CenterX, 2) + Math.Pow(y + 0.5 - b.CenterY, 2));
                if (!inText && d < b.Radius - 1)
                {
                    inside.Add(IconPainterTests.Px(p, Size, x, y));
                }
            }
        }

        var (r, g, bl) = IconPainter.BadgeColor(top);
        Assert.NotEmpty(inside);
        Assert.All(inside, px => Assert.Equal((r, g, bl, (byte)0xFF), px));
    }

    [Theory]
    [InlineData(1)]
    [InlineData(8)]
    [InlineData(10)]
    public void Text_is_white_on_the_badge(int count)
    {
        var b = IconPainter.Badge(Size, count);
        var p = IconPainter.TrayIcon(Size, count, Attention.NeedsInput);
        var (r, g, bl) = IconPainter.BadgeColor(Attention.NeedsInput);
        var white = 0;
        for (var y = b.TextTop; y < b.TextTop + b.TextHeight; y++)
        {
            for (var x = b.TextLeft; x < b.TextLeft + b.TextWidth; x++)
            {
                var px = IconPainterTests.Px(p, Size, x, y);
                Assert.True(px == (0xFF, 0xFF, 0xFF, 0xFF) || px == (r, g, bl, 0xFF), $"文字の矩形に白とバッジの色以外があります（{x}, {y}）");
                white += px == (0xFF, 0xFF, 0xFF, 0xFF) ? 1 : 0;
            }
        }

        Assert.True(white > 0, "数字がありません");
    }

    [Fact]
    public void Badge_has_a_white_ring_toward_the_icon()
    {
        var b = IconPainter.Badge(Size, 1);
        var p = IconPainter.TrayIcon(Size, 1, Attention.Error);
        // 縁の幅の中央の点に、中心がいちばん近いピクセル。
        var d = b.Radius + (b.RingWidth / 2);
        var x = (int)Math.Round(b.CenterX - (d * Math.Sqrt(0.5)) - 0.5);
        var y = (int)Math.Round(b.CenterY - (d * Math.Sqrt(0.5)) - 0.5);
        var (r, g, bl, a) = IconPainterTests.Px(p, Size, x, y);
        Assert.True(r > 0xD0 && g > 0xD0 && bl > 0xD0 && a == 0xFF, $"バッジの左上に白い縁がありません（{x}, {y}）");
    }

    [Fact]
    public void Every_count_from_1_to_10_looks_different() =>
        Assert.Equal(Counts.Length, Counts.Select(c => Convert.ToHexString(IconPainter.TrayIcon(Size, c, Attention.Done))).Distinct().Count());

    [Fact]
    public void Tray_icon_is_premultiplied()
    {
        foreach (var count in new[] { 1, 10 })
        {
            var p = IconPainter.TrayIcon(Size, count, Attention.NeedsInput);
            for (var i = 0; i < p.Length; i += 4)
            {
                Assert.True(p[i] <= p[i + 3] && p[i + 1] <= p[i + 3] && p[i + 2] <= p[i + 3], $"ピクセル {i / 4} が乗算済みではありません");
            }
        }
    }
}
```

`TrayTests.cs` の `TrayIconRendererTests` から、上の 3 つのテストを消す（残すテストは `TrayIconRenderer` 経由で新しい絵を見るので、そのまま通る）。

- [ ] **Step 2 [Claude]: スケルトンを置き、失敗を確かめる**

Run: `cd ui/avalonia; dotnet test`
Expected: 新しいテストが `NotImplementedException` で失敗する（`TrayIconRenderer` がまだ古い絵でも、消したテスト以外は通る）。`test(RED): tray icon with a badge` でコミット。

- [ ] **Step 3 [User]: `TrayIcon`、`BadgeText`、`BadgeColor`、`Badge` を実装し、`TrayIconRenderer` を `IconPainter.TrayIcon(Size, …)` に切り替える**

バッジの位置と大きさは任せる。条件はテストのとおり：
- 数字は 5×7 の字形の 2 倍（高さ 14）。
- 文字は円の 1px 内側に収める。
- 白い縁は 2px 以上。
- アプリアイコンが、1 桁では 5 割以上、`9+` では 3 割以上そのまま残る。
- 1 桁と `9+` で大きさを変えてよい。
- `9+` の `+` は細い字形（例：3 列）にしてよい。

描く順は「アプリアイコン → 白い縁の円 → 色の円 → 数字」。円の縁は Task 1 と同じく 4×4 で半透明にし、数字はピクセルにそろえて不透明に置く。

- [ ] **Step 4 [Claude]: 合格を確かめてコミット**

Run: `cd ui/avalonia; dotnet test`
Expected: すべて合格。`feat(ui): tray icon is the app icon with a count badge` でコミット。

---

### Task 3: `.ico` と `.icns` を書き出す

**Files:**
- Create: `ui/avalonia/src/CcRan.Ui.Core/Icons/PngEncoder.cs`、`ui/avalonia/src/CcRan.Ui.Core/Icons/IconFiles.cs`
- Create: `ui/avalonia/tools/CcRan.IconGen/CcRan.IconGen.csproj`（Exe、`CcRan.Ui.Core` を参照）、`ui/avalonia/tools/CcRan.IconGen/Program.cs`
- Modify: `ui/avalonia/CcRan.Ui.slnx`（`/tools/` に `CcRan.IconGen` を足す。CI の `dotnet test` でコンパイルされ続けるように）
- Create（生成物）: `ui/avalonia/src/CcRan.Ui/Assets/cc-ran-ui.ico`、`ui/avalonia/packaging/macos/cc-ran-ui.icns`
- Test: `ui/avalonia/tests/CcRan.Ui.Core.Tests/Icons/IconFilesTests.cs`、`ui/avalonia/tests/CcRan.Ui.Core.Tests/Icons/PngReader.cs`（テスト用の最小の PNG 読み取り。フィルタ 0 の RGBA 8bit だけ読めればよい）

**Interfaces:**
- Consumes: `IconPainter.AppIcon(int size)`（Task 1）
- Produces:
  - `PngEncoder.Encode(byte[] premultipliedBgra, int size) : byte[]`：RGBA 8bit（カラータイプ 6）、各行のフィルタは 0、IDAT は `ZLibStream` で圧縮。
  - `PngEncoder.ToStraightRgba(byte[] premultipliedBgra) : byte[]`：乗算を戻した RGBA（A が 0 なら 0,0,0,0。それ以外は各色を `round(c × 255 ÷ A)`）。`Encode` が書く画素はこれと同じ。
  - `IconFiles.IcoSizes : IReadOnlyList<int>`、`IconFiles.IcnsEntries : IReadOnlyList<(string Type, int Size)>`（値は Global Constraints）。
  - `IconFiles.Ico() : byte[]`、`IconFiles.Icns() : byte[]`。
  - 生成ツール：`cd ui/avalonia; dotnet run --project tools/CcRan.IconGen` で、上の 2 つのファイルを置き場所に書き出す（引数で出力先を変えられる：`-- <ico のパス> <icns のパス>`）。

- [ ] **Step 1 [Claude]: テストとテスト用の PNG 読み取りを書く**

```csharp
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
    private static List<(int Size, byte[] Png)> IcoEntries(byte[] ico) { /* 目録の幅・データの長さ・位置から切り出し、PNG の署名を確かめる */ }

    /// <summary>.icns の項目。先頭 "icns" と全体の長さ（ビッグエンディアン）を確かめ、種類 4 文字 + 長さ 4 バイトの項目を順に読む。大きさは PNG の IHDR の幅。</summary>
    private static List<(string Type, int Size, byte[] Png)> IcnsEntries(byte[] icns) { /* 同上 */ }
}
```

（`IcoEntries` と `IcnsEntries` の本体と `PngReader` はテストの補助として Claude が書く。テストの一部なので、ここは Claude の担当。）

- [ ] **Step 2 [Claude]: スケルトン（`PngEncoder`、`IconFiles`、生成ツールの `Program`）を置き、失敗を確かめる**

Run: `cd ui/avalonia; dotnet test tests/CcRan.Ui.Core.Tests`
Expected：
- `Png_keeps_the_pixels`、`Ico_holds_every_size`、`Icns_holds_every_entry` は `NotImplementedException` で失敗する。
- `Committed_icons_match_the_painter` は、ファイルがないので `FileNotFoundException` で失敗する。

`test(RED): ico and icns writers` でコミット。

- [ ] **Step 3 [User]: `PngEncoder` と `IconFiles` と生成ツールを実装する**

- PNG の CRC32 は表を使う自前の計算（標準ライブラリに CRC32 がないため）。
- `.ico` は、ヘッダー → 目録（幅・高さは 256 のとき 0、色数 0、予約 0、プレーン 1、ビット数 32、データの長さ、位置）→ PNG の順。
- `.icns` は、先頭 `icns` + 全体の長さ → 各項目（種類 + 項目の長さ〔8 + PNG の長さ〕+ PNG）。長さはビッグエンディアン。

- [ ] **Step 4 [Claude]: 生成ツールでファイルを書き出し、合格を確かめてコミット**

Run: `cd ui/avalonia; dotnet run --project tools/CcRan.IconGen; dotnet test`
Expected：
- 2 つのファイルができる（`.icns` は数百 KB 程度）。
- テストはすべて合格する。

生成したファイルも含めて `feat(ui): write the app icon as ico and icns` でコミットする。

---

### Task 4: exe・一覧ウィンドウ・`.app` にアイコンを付ける（全部 [Claude]）

**Files:**
- Modify: `ui/avalonia/src/CcRan.Ui/CcRan.Ui.csproj`（`ApplicationIcon` = `Assets\cc-ran-ui.ico`、`AvaloniaResource` に同じファイル）
- Modify: `ui/avalonia/src/CcRan.Ui/Views/SessionListWindow.axaml`（`Icon="avares://cc-ran-ui/Assets/cc-ran-ui.ico"`）
- Modify: `ui/avalonia/packaging/macos/Info.plist`（`CFBundleIconFile` = `cc-ran-ui`）、`ui/avalonia/packaging/macos/build-app.sh`（`Contents/Resources/` を作り、`packaging/macos/cc-ran-ui.icns` を入れる。なければ失敗）
- Test: `ui/avalonia/tests/CcRan.Ui.Tests/SessionListWindowTests.cs`、`ui/avalonia/tests/CcRan.Ui.Core.Tests/Icons/PackagingTests.cs`

**Interfaces:**
- Consumes: Task 3 の生成物（2 つのファイル）。

- [ ] **Step 1: テストを書く**

```csharp
// SessionListWindowTests.cs に追加
[AvaloniaFact]
public void Window_has_the_app_icon()
{
    var (window, _) = Show(Ok());
    Assert.NotNull(window.Icon);
}
```

```csharp
namespace CcRan.Ui.Core.Tests.Icons;

public sealed class PackagingTests
{
    private static string MacOs(string name) => Path.Combine(Contract.ContractPaths.Root, "ui", "avalonia", "packaging", "macos", name);

    [Fact]
    public void Info_plist_points_to_the_icon()
    {
        var plist = File.ReadAllText(MacOs("Info.plist"));
        Assert.Matches(@"<key>CFBundleIconFile</key>\s*<string>cc-ran-ui</string>", plist);
    }

    [Fact]
    public void App_bundle_script_copies_the_icon() =>
        Assert.Contains("cc-ran-ui.icns", File.ReadAllText(MacOs("build-app.sh")));
}
```

- [ ] **Step 2: 失敗を確かめる**

Run: `cd ui/avalonia; dotnet test`
Expected: 3 つの新しいテストが失敗する（`Icon` が null、plist とスクリプトに該当がない）。`test(RED): app icon on the window and the app bundle` でコミット。

- [ ] **Step 3: 設定とスクリプトを変え、合格と発行を確かめる**

Run: `cd ui/avalonia; dotnet test; dotnet publish src/CcRan.Ui -r win-x64 -c Release -o ../../publish/win-x64`（PATH に `%ProgramFiles(x86)%\Microsoft Visual Studio\Installer` を足す）
Expected：
- テストはすべて合格する。
- 発行は警告なしで成功する。
- 次のコマンドで、exe のアイコンが取り出せる：`[System.Drawing.Icon]::ExtractAssociatedIcon("…\publish\win-x64\cc-ran-ui.exe")`。幅 32 の既定ではないアイコンで、ピクセルに赤紫（`#5C1D4F` 付近）が含まれる。

`bash -n packaging/macos/build-app.sh` が通ること。README の UI の節で、`.app` とトレイの見た目の説明に触れていれば合わせる。`feat(ui): app icon on the exe, the window and the app bundle` でコミット。

- [ ] **Step 4 [User]: 実物で確かめる（spec「実物で確かめること」）**

- Windows の 100%・150%・200% 表示で、トレイのバッジの数字が読めるか。明るいタスクバーと暗いタスクバーの両方で見る。
- エラーのバッジが、赤紫の背景と見分けられるか。
- exe、タスクバー、Alt+Tab にアプリアイコンが出るか。
- macOS は、Plan 02 Task 8 の Mac の確認と合わせて、`.app` のアイコンとメニューバーを見る。
