# cc-ran

**cc-ran**（Claude Code - Realtime Activity Notifier）は、起動中の Claude Code セッションの状態（承認待ち、入力待ち、完了、エラー、作業中、コンテキスト使用率）を一覧で表示する、Windows / macOS 向けのネイティブアプリです。

- 設計：[`docs/specs/2026-11-05-cc-ran-design.md`](docs/specs/2026-11-05-cc-ran-design.md)
- 実装計画：[`docs/plans/`](docs/plans/)

## 構成

| ディレクトリ | 内容 |
|---|---|
| `contracts/` | monitor と UI の唯一の接点（スキーマ、VIEW、fixtures） |
| `monitor/` | 監視側（Zig 0.17.1）。バイナリ名は `cc-ran` |
| `ui/avalonia/` | UI 側（.NET 10 + Avalonia 12.1）。バイナリ名は `cc-ran-ui` |

## インストール（監視側の `cc-ran`）

v1 は手動で入れます。対応するのは Windows x64 と macOS arm64（Apple シリコン）です。

### 1. `cc-ran` を PATH の通った場所に置く

[Releases](https://github.com/sabiz/cc-ran/releases) から、`monitor/v<バージョン>` の zip をダウンロードします。

**Windows**（PowerShell）：`%LOCALAPPDATA%\cc-ran\bin\` に置き、ユーザーの PATH に追加します。

```powershell
$bin = "$env:LOCALAPPDATA\cc-ran\bin"
New-Item -ItemType Directory -Force $bin | Out-Null
Expand-Archive .\cc-ran-<バージョン>-windows-x64.zip -DestinationPath $bin -Force
Unblock-File "$bin\cc-ran.exe"
$userPath = [Environment]::GetEnvironmentVariable("Path", "User")
if (($userPath -split ";") -notcontains $bin) {
    [Environment]::SetEnvironmentVariable("Path", "$userPath;$bin".TrimStart(";"), "User")
}
```

**macOS**（ターミナル）：`~/.local/bin/` に置きます。署名は ad-hoc だけなので、ブラウザでダウンロードした場合は quarantine の属性を外します。

```sh
mkdir -p ~/.local/bin
unzip -o cc-ran-<バージョン>-macos-arm64.zip -d ~/.local/bin
chmod +x ~/.local/bin/cc-ran
xattr -d com.apple.quarantine ~/.local/bin/cc-ran 2>/dev/null || true
# ~/.local/bin がまだ PATH にない場合だけ
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zprofile
```

PATH を変えたら、ターミナルと Claude Code を開き直します。Claude Code が PATH を読むのは起動したときだけです。

### 2. Claude Code のプラグインを入れる

Claude Code で次を実行します。リポジトリを手元に clone している場合は、`sabiz/cc-ran` の代わりにそのパスも使えます。

```text
/plugin marketplace add sabiz/cc-ran
/plugin install cc-ran@cc-ran
```

cc-ran は Claude Code の設定ファイルを書き換えません。プラグインの有効化は Claude Code 自身が管理します。詳しくは [`plugin/README.md`](plugin/README.md) を見てください。

### 3. 確かめる

```sh
cc-ran doctor   # PATH、DB、daemon、最後に Hook を受け取った時刻を表示する。何も修正しない
cc-ran status   # セッションの一覧
```

Claude Code のセッションを 1 つ動かした後に `cc-ran doctor` を実行して、`Hook の受信: あり` と `daemon: 動作中` になっていれば導入できています。

### daemon を止める・起動し直す

Hook を受け取ると、裏で `cc-ran daemon` が起動し、動き続けます。Windows では、動いている間は `cc-ran.exe` の上書きも、データのディレクトリの削除も「使用中」で失敗します。更新や解除の前に、次で止めます（Windows も macOS も同じです）。

```sh
cc-ran daemon stop
```

`daemon を止めました。` と出れば、daemon はもう終わっています（動いていなければ `daemon は動いていません。`）。プロセスを強制終了するのではなく、daemon に止まるよう伝えて、後始末を終えてから止まります。

- 止めた後でも、次の Hook が届くと daemon はまた起動します。`cc-ran.exe` を差し替えるときは、止めたらすぐに上書きします。
- 起動し直すには `cc-ran daemon restart` を実行するか、トレイのメニューの「daemon を再起動」を選びます。
- 10 秒待っても止まらなければ `daemon が止まりません（pid ...）。` と出ます。そのときは、表示された pid のプロセスをタスク マネージャー（macOS は `kill`）で終了します。

### 設定（任意）

データのディレクトリ（Windows は `%LOCALAPPDATA%\cc-ran\`、macOS は `~/Library/Application Support/cc-ran/`）に `config.json` を置くと、次の値を変えられます。どの項目も省略でき、ファイルがなければすべて既定値です。

```json
{
  "thresholds": { "warn": 0.70, "critical": 0.90 },
  "models": { "claude-opus-4-6": 1000000 },
  "endedGraceSeconds": 300
}
```

| 項目 | 意味 | 範囲（外れたら既定値） |
|---|---|---|
| `thresholds.warn`、`thresholds.critical` | コンテキストの使用率がこの割合以上になったら、警告（warn）と危険（critical）にする | 0 より大きく 1 以下。`warn` が `critical` より大きければ両方とも既定値 |
| `models` | モデル ID ごとのコンテキストウィンドウのトークン数。組み込みの表より優先する | — |
| `endedGraceSeconds` | 終わったセッションを一覧に残しておく秒数 | 0〜86400 |

読めない JSON は、すべての項目を既定値にします。`config.json` を変えると、daemon が 2 秒ほどで読み直します（起動し直す必要はありません）。保存の途中などで一時的に読めないときは、前の設定のまま動きます。詳しくは spec の §5.1 を見てください。

### 更新

1. Claude Code のセッションが作業していないとき（作業中だと、Hook がすぐに daemon を起動し直します）に、上の手順で daemon を止めます。
2. インストールの手順 1 と同じように、新しい zip を展開して上書きします。Windows で「使用中」と出たら、もう一度 daemon を止めてから展開します。
3. 次の Hook で、新しい `cc-ran` の daemon が起動します。

### 解除

1. Claude Code の `/plugin` から、cc-ran を無効化するかアンインストールします（これで Hook が daemon を起動し直さなくなります）。
2. 上の手順で daemon を止めます。
3. `cc-ran` の実行ファイルを消し、追加した PATH を戻します。
4. データも消したい場合は、次のディレクトリを削除します。
   - Windows：`%LOCALAPPDATA%\cc-ran\`（`bin\` と、UI を入れた `ui\` もこの中にあります。先に cc-ran-ui を終了します）
   - macOS：`~/Library/Application Support/cc-ran/`

## インストール（UI の `cc-ran-ui`）

トレイ（macOS はメニューバー）に要対応の件数を出し、セッションの一覧を開くアプリです。監視側の `cc-ran` を先に入れておきます。「daemon を起動」「daemon を再起動」は、`cc-ran` を呼び出して行います。

[Releases](https://github.com/sabiz/cc-ran/releases) から、`ui/v<バージョン>` の zip をダウンロードします。

**Windows**（PowerShell）：`%LOCALAPPDATA%\cc-ran\ui\` に展開して起動します。zip には `cc-ran-ui.exe` と、一緒に必要な DLL が入っています。

```powershell
$ui = "$env:LOCALAPPDATA\cc-ran\ui"
New-Item -ItemType Directory -Force $ui | Out-Null
Expand-Archive .\cc-ran-ui-<バージョン>-windows-x64.zip -DestinationPath $ui -Force
Get-ChildItem $ui | Unblock-File
& "$ui\cc-ran-ui.exe"
```

ログオン時に起動したい場合は、`cc-ran-ui.exe` のショートカットをスタートアップ フォルダー（エクスプローラーで `shell:startup`）に置きます。

**macOS**（ターミナル）：`cc-ran-ui.app` を `/Applications` に置きます。署名は ad-hoc だけなので、ブラウザでダウンロードした場合は quarantine の属性を外します。外さないと「開発元を確認できない」と出て起動できません。

```sh
unzip -o cc-ran-ui-<バージョン>-macos-arm64.zip -d /Applications
xattr -dr com.apple.quarantine /Applications/cc-ran-ui.app
open /Applications/cc-ran-ui.app
```

Dock には出ず、メニューバーにだけアイコンが出ます。ログイン時に起動したい場合は、システム設定の「一般」→「ログイン項目」に追加します。

**更新と解除**：トレイのメニューの「終了」で閉じてから、上書きまたは削除します。Windows では、動いている間は「使用中」で上書きできません。

## リリースの作り方（メンテナー向け）

タグを push すると、[`release.yml`](.github/workflows/release.yml) が Windows と macOS でテストを流し、2 つの zip を Release に添付します。

| タグ | 添付されるもの |
|---|---|
| `monitor/v<バージョン>` | `cc-ran-<バージョン>-windows-x64.zip`、`cc-ran-<バージョン>-macos-arm64.zip` |
| `ui/v<バージョン>` | `cc-ran-ui-<バージョン>-windows-x64.zip`（exe と DLL）、`cc-ran-ui-<バージョン>-macos-arm64.zip`（`cc-ran-ui.app`） |

```sh
git tag monitor/v0.1.0
git push origin monitor/v0.1.0
git tag ui/v0.1.0
git push origin ui/v0.1.0
```

## ビルドとテスト

ビルドした実行ファイルは `monitor/zig-out/bin/` にできます。手元でビルドしたものを使うときは、`-Doptimize=ReleaseSafe` でビルドしてから、インストールの手順 1 の場所に置きます。

```sh
# monitor
cd monitor
zig build                                    # Debug ビルド（開発用。遅く、サイズも大きい）
zig build -Doptimize=ReleaseSafe             # 普段使う cc-ran はこちら（Release の zip と同じ）
zig build test
zig build -Dtarget=aarch64-macos

# UI
cd ui/avalonia
dotnet build
dotnet test
# 配布物と同じ Native AOT の発行（Windows は Visual Studio の「C++ によるデスクトップ開発」が必要）
dotnet publish src/CcRan.Ui -r win-x64 -c Release -o ../../publish/win-x64
# macOS では発行の後に .app にまとめる
dotnet publish src/CcRan.Ui -r osx-arm64 -c Release -o ../../publish/osx-arm64
bash packaging/macos/build-app.sh ../../publish/osx-arm64 ../../dist
```
