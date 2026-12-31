# cc-ran UI の洗練 実装計画

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans。各ステップに担当（**[Claude]** / **[User]**）を付けてある。**[User]** のステップでは必ず止まり、完了の連絡を受けてから再開する。GREEN を Claude に任された場合は、その範囲だけ **[User]** の実装を Claude が行う。

**Goal:** 一覧ウィンドウとトレイを、ライトとダークの両方で静かで読みやすくする。機能と表示する情報は変えない。

**Architecture:**
- 見た目は `CcRan.Ui` の AXAML とスタイルで作る。
- 色はテーマごとの辞書（`ThemeDictionaries`）に集める。状態のアイコンは Path の図形で描く。
- Core に足すのは、アイコンの図形の文字列（SVG のパス記法）だけ。読み取り、ポーリング、起動の動きは変えない。

**Tech Stack:** .NET 10、Avalonia 12.1.5（Fluent テーマ）、xUnit v3、Avalonia.Headless.XUnit。

**Spec:** `docs/specs/2026-12-30-cc-ran-ui-polish-design.md`（この計画の元）、`docs/specs/2026-11-05-cc-ran-design.md` §7.1（表示する項目）

**ブランチ：** `cc-ran-02-ui` の続き（plan 02 の Task 8 の前に行う）。

## Global Constraints

- **パッケージを足さない**（Native AOT のため）。バインディングはコンパイル済みのまま、リフレクションを使わない。`TreatWarningsAsErrors` のまま通す。
- **表示する情報は spec §7.1 のまま**。状態、名前、cwd、経過時間、コンテキストのバーと %、「推定」、モデル、種類、3 種類のバナー、空の状態。
- **コントラスト**：
  - 文字は背景に対して 4.5 以上。
  - 文字以外（状態の帯、アイコン、コンテキストのバー）は 3 以上。
  - ライトとダークの両方で満たす。計算は `ThemeContrastTests` の方法（WCAG の相対輝度、半透明は下の色に重ねてから比べる）で行う。
- **色だけに頼らない**。状態は、色、アイコンの形、状態名の 3 つで区別する。
- **装飾を入れない**。グラデーション、光彩、影の多用、点滅、動くものは使わない。
- **名前付きの要素を残す**。テストはこの名前で探す。`SessionList`、`EmptyState`、`MonitorStoppedBanner`、`PluginMissingBanner`、`ContractMismatchBanner`、`StartDaemonButton`、`ErrorText`、行の `AttentionIcon`、`AttentionLabel`、`DisplayName`、`Cwd`、`Elapsed`、`ContextBar`、`ContextText`、`EstimatedBadge`、`Model`、`Kind`。
- 要素の型を変えたらテストを合わせて直し、台帳に `Ruling:` を残す。
- ウィンドウは内容で横に広がらない（`Long_japanese_text_does_not_widen_window` を通す）。
- `CcRan.Ui.Core` から Avalonia を参照しない。

## 進め方（すべてのタスクで共通）

1. **[Claude]** テストを書き、必要ならスケルトン（`throw new NotImplementedException()`）を置く。
2. **[Claude]** `cd ui/avalonia; dotnet test` で、新しいテストが期待どおりに失敗することを確かめ、`test(RED): ...` でコミットする。
3. **[User]** 実装する。
4. **[Claude]** `dotnet test` で GREEN を確かめ、`feat(ui): ...` または `style(ui): ...` でコミットする（ユーザーがコミットした場合は確かめるだけ）。

ユーザーの `cc-ran-ui` が起動中だと、`bin/` がロックされてビルドできない。その場合は止めてもらうか、UI のテストだけ `dotnet test tests/CcRan.Ui.Tests --artifacts-path <一時フォルダ>` で実行する。Core のテストはリポジトリの外では動かない（`ContractPaths` がリポジトリのルートを探すため）。

## Review Focus

設計メモが前提にしているのに、見落としやすい条件。テストは担当のタスクに入れてある。

1. **起動中に OS のテーマが変わる**：色がすぐ切り替わり、コントラストを保つ（Task 2 `Colors_follow_a_theme_change_while_open`）。
2. **狭いウィンドウ（最小幅 360）と長い名前**：名前と経過時間が重ならない（Task 1 `Name_and_elapsed_do_not_overlap_at_min_width`）。
3. **セッションが多い（50 件）**：縦にスクロールでき、横には広がらない（Task 1 `Many_rows_scroll_vertically_without_widening`）。
4. **不明な状態（`Attention.Unknown`）**：アイコン、帯、色が欠けずに出て、コントラストも満たす（Task 1、Task 2 のテストに Unknown を含める）。
5. **トレイのアイコンの縁と数字**：縁がなめらかで、数字が円からはみ出さない。10 以上は `9+`（Task 4）。

---

### Task 1: 行のレイアウトと状態のアイコン

**Files:**
- 変更：`ui/avalonia/src/CcRan.Ui.Core/SessionItemViewModel.cs`、`ui/avalonia/src/CcRan.Ui/Views/SessionListWindow.axaml`
- 作成：`ui/avalonia/src/CcRan.Ui/Views/IconGeometry.cs`
- テスト：`ui/avalonia/tests/CcRan.Ui.Core.Tests/ViewFacingPropertiesTests.cs`、`ui/avalonia/tests/CcRan.Ui.Tests/SessionListWindowTests.cs`

**Interfaces:**
- Produces：
  - `SessionItemViewModel.AttentionIconPath : string`。SVG のパス記法で、16×16 の座標で描く。8 つの値（7 状態と Unknown）がすべて違う。`AttentionGlyph` はこれに置き換えて消す（Ruling を残す）。
  - `IconGeometry : IValueConverter`。`string` を `Geometry.Parse` で `Geometry` にし、同じ文字列は使い回す。null と空文字は null。
  - 行の外側の `Border x:Name="SessionRow"`。`BorderThickness="0,0,0,1"`（下だけの区切り線）。
  - 左端の帯 `Border x:Name="StateStripe"`。幅 4、`views:StateClass.Name="{Binding AttentionClass}"`。
  - `AttentionIcon` は `Path` にする。`Data` は `AttentionIconPath` を `IconGeometry` で変換したもの。クラスは `AttentionClass`。

- [ ] **Step 1 [Claude]: テストを書く**

  Core（`ViewFacingPropertiesTests`）：
  - `Every_attention_has_its_own_icon_path`：全 `Attention` の値で、`AttentionIconPath` が空でなく、8 つとも違う。
  - `Every_attention_has_its_own_glyph` は消す。

  UI（`SessionListWindowTests`）：
  - `Each_attention_gets_its_class_icon_and_label`（直す）：
    - `AttentionIcon` を `Path` で探す。
    - 7 行それぞれで `Data` が null でなく、`Classes` に `attention-*` がある。
    - `AttentionLabel` の文字が 7 つとも違う。
  - `Each_row_has_a_state_stripe_with_its_class`：
    - 7 状態と Unknown の 8 行で、`StateStripe` が 8 個ある。
    - それぞれが表示されていて、`Classes` にその行の `attention-*` がある。
  - `Rows_are_separated_not_boxed`：すべての `SessionRow` で、`BorderThickness` の Left、Top、Right が 0、Bottom が 0 より大きい。
  - `Elapsed_sits_on_the_name_line_at_the_right_edge`（幅 640）：
    - `Elapsed` の上端と `DisplayName` の上端の差が 4px 以内。
    - `Elapsed` の右端と `SessionRow` の右端の差が 24px 以内。
    - `DisplayName.FontSize > Cwd.FontSize`。
  - `Name_and_elapsed_do_not_overlap_at_min_width`（幅 360、長い日本語の名前）：`DisplayName` の右端が `Elapsed` の左端以下。
  - `Many_rows_scroll_vertically_without_widening`（幅 480、高さ 400、50 行）：
    - ウィンドウの幅が 480 のまま。
    - 一覧の `ScrollViewer` の `Extent.Height > Viewport.Height`。
    - `Extent.Width <= Viewport.Width + 0.5`。

- [ ] **Step 2 [Claude]: RED を確かめてコミットする**

  `cd ui/avalonia; dotnet test`
  Expected：
  - 新しいテストが失敗する（`AttentionIconPath` は `NotImplementedException`、`StateStripe` や `SessionRow` は見つからない）。
  - 既存のテストは通る。

  コミット：`test(RED): row layout and state icons`

- [ ] **Step 3 [User]: 実装する**
  - `AttentionIconPath` を足し、`IconGeometry` を作る。
  - 行を、帯、アイコンと名前と経過時間、状態名と cwd、バーと小さいラベルの 3 段に組み直す。
  - 行の箱をやめ、マウスを乗せたら背景を少し変える（`:pointerover`）。
  - 形、余白、文字の大きさは任せる。

- [ ] **Step 4 [Claude]: GREEN を確かめる**

  `cd ui/avalonia; dotnet test`
  Expected：Core と UI のすべてが成功する。

---

### Task 2: テーマごとの色

**Files:**
- 作成：`ui/avalonia/src/CcRan.Ui/Views/Theme.axaml`（`ResourceDictionary`。ライトとダークの `ThemeDictionaries`）
- 変更：
  - `ui/avalonia/src/CcRan.Ui/App.axaml`（`Theme.axaml` を `MergedDictionaries` に入れる）
  - `ui/avalonia/src/CcRan.Ui/Views/SessionListWindow.axaml`（固定の色をやめ、`DynamicResource` にする。`c79e853` でウィンドウに置いたバナーとエラーの色も `Theme.axaml` に移す）
- テスト：`ui/avalonia/tests/CcRan.Ui.Tests/ThemeContrastTests.cs`

**Interfaces:**
- Consumes：Task 1 の `StateStripe`、`AttentionIcon`（Path）、`SessionRow`。
- Produces：リソースのキー。
  - 状態：`Attention.<名前>.Foreground`（文字）、`Attention.<名前>.Accent`（帯とアイコン）。`<名前>` は `NeedsPermission`、`NeedsInput`、`Error`、`Done`、`Working`、`Idle`、`Ended`、`Unknown`。
  - コンテキスト：`Context.Ok`、`Context.Warn`、`Context.Critical`、`Context.Unknown`。
  - 文字：`Text.Secondary`（cwd、経過時間、モデル、種類、%）。
  - 区切り線と行：`Row.Separator`、`Row.HoverBackground`。
  - バナー（移すだけ）：`BannerBackground`、`BannerBorder`、`BannerForeground`、`BannerSecondaryForeground`、`ErrorForeground`。

- [ ] **Step 1 [Claude]: テストを書く**（すべてライトとダークの Theory）

  使う seed と行：7 状態と Unknown を 1 行ずつ。コンテキストは Ok、Warn、Critical、Unknown。

  - `State_label_text_is_readable`：すべての `AttentionLabel` の文字の色で、ウィンドウの背景に対して 4.5 以上。
  - `State_stripe_and_icon_are_visible`：すべての `StateStripe.Background` と `AttentionIcon.Fill` で、ウィンドウの背景に対して 3 以上。
  - `Context_bar_is_visible`：表示されている `ContextBar.Foreground` で、ウィンドウの背景に対して 3 以上。
  - `Secondary_text_is_readable`：すべての `Cwd`、`Elapsed`、`Model`、`Kind`、`ContextText` で 4.5 以上。
  - `Colors_follow_a_theme_change_while_open`：
    - ライトで開いてから `RequestedThemeVariant` をダークに変え、`Dispatcher.UIThread.RunJobs()` を呼ぶ。
    - その後、`State_label_text_is_readable` と同じ条件を満たす。
    - 少なくとも 1 つの `AttentionLabel` の色が、変える前と違う。
  - 既存の `Banner_text_is_readable`、`Error_text_is_readable` はそのまま通す。

- [ ] **Step 2 [Claude]: RED を確かめてコミットする**

  `cd ui/avalonia; dotnet test tests/CcRan.Ui.Tests`
  Expected：
  - ダークで、今の固定の色（`#616161` など）がコントラストの基準を下回って失敗する。
  - テーマの切り替えのテストは、色が変わらないので失敗する。

  コミット：`test(RED): theme colors and contrast for rows`

- [ ] **Step 3 [User]: 実装する**
  - `Theme.axaml` に上のキーを、ライトとダークで定義する。
  - ウィンドウのスタイル（`attention-*`、`context-*`、`secondary`、区切り線、`:pointerover`）を `DynamicResource` で引く。
  - 色の値は任せる。条件は基準を満たすこと。
  - トレイのアイコンの色（`TrayIconRenderer` の固定値）は変えない。

- [ ] **Step 4 [Claude]: GREEN を確かめる**

  `cd ui/avalonia; dotnet test`
  Expected：すべて成功する。

---

### Task 3: バナー

**Files:**
- 変更：`ui/avalonia/src/CcRan.Ui/Views/SessionListWindow.axaml`
- テスト：`ui/avalonia/tests/CcRan.Ui.Tests/SessionListWindowTests.cs`

**Interfaces:**
- Consumes：
  - Task 1 の `IconGeometry`。
  - Task 2 のバナーの色のキー。
- Produces：各バナーの中の要素。
  - `TextBlock x:Name="BannerTitle"`（太字）。
  - `TextBlock x:Name="BannerBody"`。
  - `Path x:Name="BannerIcon"`。

- [ ] **Step 1 [Claude]: テストを書く**

  - `Banners_have_icon_title_and_body`（Theory。3 つのバナー）：
    - `BannerIcon` の `Data` が null でない。
    - `BannerTitle` の `FontWeight >= FontWeight.SemiBold`。
    - タイトルと本文の文字は、次のとおり。

    | バナー | `BannerTitle` | `BannerBody` |
    |---|---|---|
    | `MonitorStoppedBanner` | `監視停止中` | `daemon が動いていないので、表示が古いかもしれません。次の Hook で起動します。` |
    | `PluginMissingBanner` | `プラグイン未導入` | `まだ Hook を受け取っていません。Claude Code で次の 2 つを実行してください。` |
    | `ContractMismatchBanner` | `バージョン不一致` | `監視側（cc-ran）と UI（cc-ran-ui）の版が合いません。両方を同じリリースにそろえてください。` |

  - `Start_button_sits_right_of_the_banner_text`：`StartDaemonButton` の左端が、`MonitorStoppedBanner` の `BannerBody` の右端以上。
  - 既存のテストはそのまま通す。
    - `Missing_plugin_shows_its_banner_with_the_doctor_hint`（`/plugin install cc-ran@cc-ran` と `cc-ran doctor`）。
    - `Stopped_daemon_shows_its_banner_with_the_start_button`。
    - `Banner_text_is_readable`。

- [ ] **Step 2 [Claude]: RED を確かめてコミットする**

  `cd ui/avalonia; dotnet test tests/CcRan.Ui.Tests`
  Expected：`BannerTitle`、`BannerBody`、`BannerIcon` が見つからずに失敗する。

  コミット：`test(RED): banner layout`

- [ ] **Step 3 [User]: 実装する**
  - バナーを、アイコン、タイトル、本文の順に詰め、ボタンを右に置く。
  - 今の「見出し：本文」の 1 文は、タイトルと本文に分ける。
  - プラグイン未導入のコマンド 2 行と `cc-ran doctor` の案内は、本文の下に残す。

- [ ] **Step 4 [Claude]: GREEN を確かめる**

  `cd ui/avalonia; dotnet test`
  Expected：すべて成功する。

---

### Task 4: トレイのアイコン

**Files:**
- 変更：`ui/avalonia/src/CcRan.Ui/TrayIconRenderer.cs`
- テスト：`ui/avalonia/tests/CcRan.Ui.Tests/TrayTests.cs`（`TrayIconRendererTests`）

**Interfaces:**
- Consumes：なし。
- Produces：`RenderPixels(int, Attention?)` と `Render(int, Attention?)` のシグネチャは今のまま。
  - `RenderPixels` は**乗算済みアルファ**の BGRA を返す（`Render` が `AlphaFormat.Premul` で使うため）。
  - 縁の半透明のピクセルは、RGB をアルファで掛けた値にする。

- [ ] **Step 1 [Claude]: テストを書く**

  - `Circle_edge_is_anti_aliased`：`(1, Done)` と `(0, null)` のそれぞれで、`0 < alpha < 255` のピクセルが 16 個以上ある。
  - `Pixels_are_premultiplied`：すべてのピクセルで、B、G、R がそれぞれアルファ以下。
  - `Digits_stay_inside_the_circle`：1 から 10 の件数で、白（B=G=R=A=255）のピクセルがすべて中心から 13px 以内にある。
  - `Digits_are_tall_enough`：件数 8 で、白のピクセルの縦の幅が 12px 以上。
  - `Every_count_from_1_to_10_looks_different`：1 から 10 で、10 個のピクセル列がすべて違う。
  - 既存のテストはそのまま通す。
    - `Render_is_32_by_32`。
    - `Render_differs_by_top_attention`。
    - `Render_differs_by_count`。
    - `Ten_and_more_look_the_same`。
    - `Corners_are_transparent_and_the_center_is_not`。

- [ ] **Step 2 [Claude]: RED を確かめてコミットする**

  `cd ui/avalonia; dotnet test tests/CcRan.Ui.Tests`
  Expected：
  - `Circle_edge_is_anti_aliased` が失敗する（今の縁は 0 か 255 だけ）。
  - `Digits_stay_inside_the_circle` が失敗する（今の `9+` は角が 13px より外に出る）。
  - ほかの新しいテストは、今のコードでも通ることがある。実装を変えたときの見張りとして残す。

  コミット：`test(RED): smoother tray icon`

- [ ] **Step 3 [User]: 実装する**
  - 縁は、1 ピクセルを細かく分けて覆う割合を数える方法で作る（4×4 のサンプルなど）。
  - 数字は、フォントに頼らず決まったピクセルになる方法で描く。点の字形を大きくする、角を落とす、などは任せる。

- [ ] **Step 4 [Claude]: GREEN を確かめる**

  `cd ui/avalonia; dotnet test`
  Expected：すべて成功する。

---

### Task 5: タイトルバー（2026-12-31 追加）

**Files:**
- 変更：`ui/avalonia/src/CcRan.Ui/Views/SessionListWindow.axaml`
- テスト：`ui/avalonia/tests/CcRan.Ui.Tests/SessionListWindowTests.cs`、`ThemeContrastTests.cs`

**Interfaces:**
- Consumes：Task 2 の色のキー（`Text.Secondary`）。
- Produces：`Border x:Name="TitleBar"`（`ElementRole` は `TitleBar`）と、その中の `TextBlock x:Name="TitleText"`（「cc-ran」）。

- [ ] **Step 1 [Claude]: テストを書く**
  - `Window_extends_into_the_title_bar_and_keeps_system_buttons`：`ExtendClientAreaToDecorationsHint` が true、`WindowDecorations` が `Full`。
  - `Title_bar_is_draggable_and_shows_the_name`：`TitleBar` の `ElementRole` が `TitleBar`、`TitleText` が「cc-ran」で、タイトルバーの中央にある（左右の余白の差が 1px 以内）。
  - `Title_bar_is_on_top_of_everything`：`TitleBar` の上端が 0、高さが 32 以上。バナーと一覧の上端は `TitleBar` の下端以上。
  - `Title_text_is_readable`（ライトとダーク）：`TitleText` のコントラスト比が 4.5 以上。
- [ ] **Step 2 [Claude]: RED を確かめてコミットする**（`test(RED): custom title bar`）
- [ ] **Step 3 [Claude、ユーザーの委任]: 実装する**
- [ ] **Step 4 [Claude]: GREEN を確かめる**（`cd ui/avalonia; dotnet test`）

---

### Task 6: 行のクリック（2026-12-31 追加）

**Files:**
- 作成：`ui/avalonia/src/CcRan.Ui.Core/SessionActions.cs`（`ISessionActions`）、`ui/avalonia/src/CcRan.Ui/DesktopSessionActions.cs`
- 変更：`SessionItemViewModel.cs`、`SessionListViewModel.cs`、`Views/SessionListWindow.axaml(.cs)`、`App.axaml.cs`
- テスト：`tests/CcRan.Ui.Core.Tests/SessionActionsTests.cs`、`tests/CcRan.Ui.Tests/SessionListWindowTests.cs`、`tests/CcRan.Ui.Tests/DesktopSessionActionsTests.cs`

**Interfaces:**
- `ISessionActions`（Core）：`bool TryOpenFolder(string path, out string? error)`、`bool TryCopyText(string text, out string? error)`。例外は出さない。
- `SessionListViewModel(TimeProvider time, DaemonLauncher? launcher = null, ISessionActions? actions = null)`。`OpenFolder(SessionItemViewModel)`、`CopyPath(SessionItemViewModel)`。失敗は `LastError` に出す（読み取り → daemon の起動 → 行の操作の順に優先）。次の行の操作の成功で消す。
- `SessionItemViewModel(SessionRow row, TimeProvider time, SessionListViewModel? owner = null)`。`OpenFolderCommand`、`CopyPathCommand`（owner と cwd がなければ実行できない）。
- `DesktopSessionActions(Func<TopLevel?> topLevel, Func<ProcessStartInfo, string?>? start = null)`（UI）。フォルダがなければ「フォルダが見つかりません：<path>」。Windows は `explorer.exe`、Mac は `open`、Linux は `xdg-open` に、パスを 1 つの引数で渡す。コピーは `TopLevel.Clipboard`。
- 行の `Border SessionRow`：左クリック（`Tapped`）で `OpenFolderCommand`。`ContextMenu` に「フォルダを開く」「パスをコピー」。`Cursor` は Hand。

- [ ] **Step 1 [Claude]: テストとスケルトンを書く**
- [ ] **Step 2 [Claude]: RED を確かめてコミットする**（`test(RED): row click actions`）
- [ ] **Step 3 [User]: 実装する**
- [ ] **Step 4 [Claude]: GREEN を確かめる**（`cd ui/avalonia; dotnet test`）

---

## 最後の確認

- [ ] **[Claude]** `cd ui/avalonia; dotnet test`
  Expected：Core と UI のすべてが成功し、警告がない。
- [ ] **[User]** 目視確認。
  - OS をライトにして、seed の one-of-each、japanese-long、context-levels、no-hooks、contract-2、empty、`--stale` を見る。ダークでも同じものを見る。
  - 手順は、一時フォルダの `seed.cs` を使う前回と同じ。
  - トレイのアイコンは、件数 0、1、9+ を見る。
- [ ] **[Claude]** 指摘があれば、テストで再現してから直す（RED → GREEN）。なければ plan 02 の Task 8 に戻る。
