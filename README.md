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

### daemon を止める

Hook を受け取ると、裏で `cc-ran daemon` が起動し、動き続けます（止めても、次の Hook でまた起動します）。Windows では、動いている間は `cc-ran.exe` の上書きも、データのディレクトリの削除も「使用中」で失敗します。更新や解除の前に、次で止めます。

```powershell
# Windows（PowerShell）
Stop-Process -Name cc-ran -ErrorAction SilentlyContinue
```

```sh
# macOS
pkill -f "cc-ran daemon"
```

止めた後に `cc-ran doctor` を実行して、`daemon: 停止中` になっていることを確かめます（止めてから 10 秒ほどで、停止中と表示されます）。

### 更新

1. Claude Code のセッションが作業していないとき（作業中だと、Hook がすぐに daemon を起動し直します）に、上の手順で daemon を止めます。
2. インストールの手順 1 と同じように、新しい zip を展開して上書きします。Windows で「使用中」と出たら、もう一度 daemon を止めてから展開します。
3. 次の Hook で、新しい `cc-ran` の daemon が起動します。

### 解除

1. Claude Code の `/plugin` から、cc-ran を無効化するかアンインストールします（これで Hook が daemon を起動し直さなくなります）。
2. 上の手順で daemon を止めます。
3. `cc-ran` の実行ファイルを消し、追加した PATH を戻します。
4. データも消したい場合は、次のディレクトリを削除します。
   - Windows：`%LOCALAPPDATA%\cc-ran\`（`bin\` もこの中にあります）
   - macOS：`~/Library/Application Support/cc-ran/`

### リリースの作り方（メンテナー向け）

タグ `monitor/v<バージョン>` を push すると、[`release.yml`](.github/workflows/release.yml) が Windows と macOS でテストを流し、2 つの zip を Release に添付します。

```sh
git tag monitor/v0.1.0
git push origin monitor/v0.1.0
```

## ビルドとテスト

```sh
# monitor
cd monitor
zig build
zig build test
zig build -Dtarget=aarch64-macos

# UI
cd ui/avalonia
dotnet build
dotnet test
```
