# E2E

実際の Claude Code と、導入した `cc-ran` を組み合わせて確かめるスクリプトです。自動テスト（`zig build test`）では確かめられない、「本物の Claude Code が、どの操作でどの Hook を出すか」を見ます。

## 監視側（Windows）：`monitor-windows.ps1`

前提：

- README の手順で `cc-ran` を PATH に置き、プラグイン `cc-ran@cc-ran` を入れてある。
- PowerShell 7（`pwsh`）。

```powershell
pwsh -File e2e\monitor-windows.ps1            # 手順 1〜10 をすべて
pwsh -File e2e\monitor-windows.ps1 -Only 2,3  # 一部の手順だけ
pwsh -File e2e\monitor-windows.ps1 -Check     # 準備の確認だけ（doctor、DB、v_sessions）
```

- スクリプトが `%TEMP%\cc-ran-e2e-<日時>\` を作り、そこで Claude Code を別のウィンドウに起動します。
- 承認のダイアログを必ず出すため、そのウィンドウだけ `--permission-mode default` と `--settings`（`Write` と `Edit` を毎回聞く設定。テスト用のフォルダに置く）を付けて起動します。ユーザーの設定ファイルは変えません。
- 「▶」の案内に従って Claude Code のウィンドウで操作すると、スクリプトが状態の変化を待って、自動で判定します。
- 結果は、そのフォルダの `results.md` に書きます（手順ごとに OK、NG、記録、中止）。
- スクリプトが読むのは、`cc-ran.db` の公開 VIEW（読み取り専用。Windows に入っている `winsqlite3.dll` を使う）と、`~/.claude/sessions/*.json` だけです。どちらにも書き込みません。
- 手順 9 だけ、cc-ran の daemon のプロセスを止めます（次の Hook で起動し直すことを確かめるため）。
- 手順 8 では、`ended` の行が消えるまで最大 7 分待ちます。

| 手順 | 確かめること |
|---|---|
| 1 | `cc-ran doctor` と `status` の日本語が、コンソールで文字化けしない |
| 2 | 承認のダイアログで `needs_permission` になる。表示中のセッションファイルの `status` を記録する |
| 3 | 許可すると `working` → `done`。拒否すると `needs_permission` が解除される |
| 4 | 応答の後に `done`、次の入力で `working` |
| 5 | Esc で中断すると `idle` になる（セッションファイルが idle になってからの秒数。cc-ran が idle になるまで、セッションファイルの `status`、`statusUpdatedAt`、項目の名前と型（値は記録しない）の変化を 0.5 秒ごとに記録する） |
| 6 | 承認のダイアログを Esc で閉じたときの状態を記録する |
| 7 | `/clear` と `/resume` で行が重複しない |
| 8 | `/exit` で `ended`、ウィンドウを閉じても daemon が残る、5 分ほどで行が消える |
| 9 | daemon を止めても、次の Hook で起動し直す |
| 10 | セッションを 2 つ並べ、並列のサブエージェントの承認待ちが、答え終わるまで消えない。判定は「セッションファイルが `waiting`（ダイアログの表示中）の間は `needs_permission`」。行ごとのセッションファイルの `status` と `statusUpdatedAt` も時刻つきで記録する。前の手順の `needs_permission` が残っていると判定できないので、`-Only 10` で単独で実行する |

macOS 用は、まだありません（plan 01 Task 10 Step 5 で用意します）。
