# cc-ran 基盤の検証結果

plan 00 の検証で分かったことを記録します。spec への反映は Task 11 で行います。

## Hook リファレンスの確認（2026-11-06、`code.claude.com/docs/en/hooks.md`）

plan 01 の reducer に影響する点です。

| 分かったこと | 影響 |
|---|---|
| `SessionStart` は `source` が `startup` / `resume` / `clear` / `compact` / `fork` のときに発火する。`compact` は作業の途中でも発火する | **spec §3.1 の修正が必要**。`compact` で `idle` に戻してはいけない。`events.session_start_source` を追加した（本文ではなく列挙値） |
| `/clear` は `SessionEnd(reason=clear)` の後に、新しい `session_id` で `SessionStart(source=clear)` を出す。このとき `model` は省略されることがある | `/clear` の後のセッションの扱いは Hook だけで判定できる |
| `SubagentStop` は Claude Code の内部エージェント（プロンプト候補、`/btw` など）でも発火する。サブエージェント内の Hook には `agent_id` が付く | `needs_*` を `SubagentStart` / `SubagentStop` やバックグラウンドのサブエージェントの作業イベントで解除すると、本当は承認待ちなのに消えるおそれがある。plan 01 の遷移表で扱う |
| `Notification(permission_prompt)` は約 6 秒遅れて発火し、`PermissionRequest` はすぐに発火する | 承認待ちの検知は `PermissionRequest` が主で、通知は保険 |
| `agent_completed` と `agent_needs_input` は agent view を開いているときだけ発火する | `bg` セッションの完了検知はこれだけに頼らない |
| `Stop` には `background_tasks` と `session_crons` があり、「完了」ではなく「バックグラウンド作業の待ち」の場合がある | v1 では区別しない（`done` として扱う）。将来の候補 |
| `SessionEnd` の既定のタイムアウトは 1.5 秒だが、hook ごとの `timeout` で延びる | `timeout: 5` のままでよい |

## セッションファイルのキー（2026-11-06 の観測）

`asksForConvertedSkills`、`cwd`、`entrypoint`、`kind`、`messagingSocketPath`、`name`、`nameSince`、`nameSource`、`peerFeatures`、`peerProtocol`、`pid`、`pidDomain`、`procStart`（文字列）、`sessionId`、`startedAt`、`status`、`statusUpdatedAt`、`updatedAt`、`version`（2026-12-29 の観測で `promptedAt` が増え、`status` には `waiting` もあった）

## §12-2 Zig 0.17 + SQLite + クロスコンパイル（確認済み）

| 項目 | 結果 |
|---|---|
| SQLite | 3.54.1 の amalgamation を `monitor/vendor/sqlite/` に同梱。`extern` の手書きの宣言で動く |
| クロスコンパイル | Windows から `aarch64-macos` へ通る。出力は Mach-O arm64 で、macOS runner でそのまま実行できる |
| 日本語を含むパス | Windows と macOS の両方で DB を作成できる。`cwd` の日本語も読み書きで一致する |
| 所要時間（起動 → WAL → INSERT → 読み戻し → 終了） | Windows は中央値 20.9ms（何もしない exe は 12.3ms）。macOS は 1 回 約 9ms。目標の 50ms 未満を満たす |
| SQL の埋め込み | `b.path("../contracts/...")` と `addAnonymousImport` で `@embedFile` できる |

plan 01 への注意：

- `SQLITE_TRANSIENT`（-1）は aarch64 の関数ポインタのアラインメントを満たさないので、`Destructor` の型を `align(1)` にしている。x86_64 だけではコンパイルエラーにならないので、CI のクロスコンパイルが必要。
- `synchronous=NORMAL` で測定している。

## §12-3 Native AOT（一部確認済み）

| 項目 | Windows | macOS |
|---|---|---|
| `Microsoft.Data.Sqlite` の AOT 発行 | 成功、警告なし（exe 2.5MB + `e_sqlite3.dll`） | 成功（2.7MB + `libe_sqlite3.dylib`） |
| `Mode=ReadOnly`、WAL の DB、`v_monitor` の読み取り | 動く | 動く |
| 他の接続の書き込みを `PRAGMA data_version` で検知 | できる | できる |
| 読み取り専用の接続での書き込み | `SqliteException` code 8 | 同じ |
| 存在しない DB を開く | `SqliteException` code 14、ファイルは作られない | 同じ |
| Avalonia の TrayIcon と NativeMenu の AOT 発行 | 成功、警告なし（exe 16.7MB + ネイティブ DLL 3 個） | 成功（exe 14.6MB） |
| トレイの目視確認 | ユーザーが確認（2026-11-06） | 未確認 |

- 同梱の SQLite は 3.53.3 で、`unixepoch('subsec')` に必要な 3.42 以上を満たす。
- Native AOT の exe には、隣にネイティブライブラリが必要（単一ファイルにはならない）。配布の zip に含める。
- **Windows の AOT には Visual Studio の C++ ツールが必要で、`vswhere.exe` が PATH にないと ILCompiler 10.0.14 の発行が失敗する。** 発行するときは `%ProgramFiles(x86)%\Microsoft Visual Studio\Installer` を PATH に足す。README に書く。

## §12-4 切り離した daemon（確認済み）

- macOS：`fork` → `setsid` → stdio を `/dev/null` に切り替え → `execvp` で起動した子プロセスは、親のプロセスグループを `kill -9` で終了させても動き続ける。
- Windows：`bInheritHandles = FALSE` で起動すると Hook はすぐに終わる（SessionStart の Hook は最大 18ms）。Hook の配下は Job Object の中だが、`BREAKAWAY_OK` と `SILENT_BREAKAWAY_OK` が立っていて、`KILL_ON_JOB_CLOSE` はない。
- `CREATE_BREAKAWAY_FROM_JOB` の有無にかかわらず、子プロセスは `/exit` の後も動き続けた（なしの場合、終了から 125 秒以上）。**フラグは不要。** 確認したのは PowerShell のターミナルから起動した場合だけで、ターミナルを閉じた場合、VS Code 拡張、デスクトップアプリは未確認。

## §12-5 `procStart`（Windows は確認済み、macOS はユーザーが後日確認）

- Windows：`procStart` は OS のプロセス開始時刻の FILETIME（`Process.StartTime` の `ToFileTimeUtc()`）を 10 進の文字列にしたものと、3 セッションすべてで完全に一致した。
- `startedAt` は OS のプロセス開始時刻より 0.7〜6 秒遅れる。**plan 00 の「±2 秒」の代替案は成り立たない。**

## §12-6 プラグインの Hook（Windows で確認済み）

`claude --plugin-dir <repo>/plugin` で実際のセッションを 2 回動かした結果です。

- Hook は PATH 上の `cc-ran` を呼べる。エラーは 0 件で、処理時間は中央値 1ms、最大 18ms（プローブの値で、SQLite は含まない）。
- `SessionStart` の `model` は `claude-opus-5-5` で、`[1m]` は付かない。
- 実際のキーは fixtures に反映した。`SessionStart` には `prompt_id` がなく、`scratchpad_dir` はすべてのイベントにある。
- **`Stop` の後に、内部エージェントの `SubagentStop` が届いた**（`SubagentStart` なし、`last_assistant_message` なし）。

**未確認：**

- `PermissionRequest` と `Notification` は発生しなかった（試したコマンドは承認なしで実行された）。承認待ちの検知は、公式ドキュメントのスキーマに基づく。plan 01 の E2E で必ず確認する。
- `/plugin marketplace add` と `/plugin install` の経路（`claude plugin validate` は通っている）。

## plan 00 の後に追加した設計判断（2026-11-06）

- **daemon の復旧**：ユーザーの判断で、SessionStart だけでなく、すべての Hook で heartbeat を確認して起動する。
- **ユーザーの中断**：公式の Hook リファレンスに「`Stop` はユーザーの中断では発火しない」とある。セッションファイルの `status` で `working` を補正する（spec §3.2）。
- **daemon の作業ディレクトリ**：データディレクトリにする。spike では null（親の cwd を継承）で動かしていた。

## plan 01 の E2E（2026-12-27、Windows、一部だけ）

`fc65af3` を手元で `ReleaseSafe` でビルドし、README の手順で `%LOCALAPPDATA%\cc-ran\bin\` に置いて PATH に追加した結果です。プラグインは `/plugin marketplace add <リポジトリのパス>` で追加しました（`cc-ran@cc-ran` は以前から入っていた）。

**確認できたこと：**

- `/plugin marketplace add` でローカルのパスを追加できる（「Added marketplace: cc-ran」）。§12-6 の未確認だった経路のうち、ローカルのパスの場合。
- Hook を受け取る前の `cc-ran doctor`：DB とデータの「まだありません」、daemon の停止中、プラグインの導入手順が出る。PATH の上の `cc-ran.exe` を見つける。
- セッションを再起動した後の `cc-ran doctor`：DB は書き込み可、daemon は動作中、Hook の受信はあり（最後の時刻つき）。Hook から daemon が切り離して起動された。
- Windows Terminal で、`cc-ran doctor` の日本語が文字化けしない（WriteConsoleW の経路）。

**後回しにしたこと（plan 01 Task 10 Step 3 の残り）：**

- 承認のダイアログ（`needs_permission`、許可と拒否）と、表示中のセッションファイルの `status`（spec §3.2 の `needs_*` の補正を決めるため）。
- `done` → `working`、Esc での中断から `idle`、Esc でダイアログを閉じたときの状態。
- `/clear` と `/resume` で行が重複しないこと、`/exit` の後の `ended` と 5 分後の削除、ターミナルを閉じた後の daemon。
- daemon を止めた後の復旧、並列のサブエージェントの承認待ち。
- `/plugin marketplace add sabiz/cc-ran`（GitHub の経路）と、Release の zip からの導入。
- Mac での確認（Task 10 Step 5、`procStart` の形式を含む）。

**気づいたこと：** `cc-ran doctor` の最後の Hook の時刻は UTC で出るので、日本時間と 9 時間ずれて見える（直すかどうかは未定）。

## plan 01 の E2E（2026-12-29、Windows、手順 1〜10）

`e2e/monitor-windows.ps1` で確かめた結果です。Claude Code は、このスクリプトがセッションだけに効く設定（`--permission-mode default` と、`Write` と `Edit` を毎回聞く `--settings`）で起動しました。ユーザーの設定ファイルは変えていません。原因を調べるため、テスト用のフォルダのセッションについて、`cc-ran.db` の events（種類、時刻、`agent_id`、`notification_type` だけ）を読み取り専用で読みました。

| 手順 | 結果 | 使った cc-ran |
|---|---|---|
| 1 doctor と status の日本語 | OK | `bf5144a` |
| 2 承認のダイアログで `needs_permission` | OK | `bf5144a` |
| 3 許可して `working` → `done`、拒否して解除 | OK（拒否は修正後） | 許可は `bf5144a`、拒否は `ad3da7b` |
| 4 応答の後に `done`、次の入力で `working` | OK | `bf5144a` |
| 5 Esc の中断から `idle` | OK（3.1 秒） | `ad3da7b` |
| 6 Esc で閉じたダイアログ | OK（修正後、数秒で `idle`） | `ad3da7b` |
| 7 `/clear` と `/resume` で行が重複しない | OK | `bf5144a` |
| 8 `/exit` で `ended`、ウィンドウを閉じても daemon が残る、約 5 分で削除 | OK（4.9 分） | `bf5144a` |
| 9 daemon を止めても、次の Hook で起動し直す | OK | `bf5144a` |
| 10 並列のサブエージェントの承認待ちが、答え終わるまで消えない | OK（修正後） | `ad3da7b` |

**Claude Code の動きで分かったこと：**

- セッションファイルの `status` は、作業中は `busy`、**どれかのダイアログが出ている間は `waiting`**、それ以外は `idle`。`waiting` は、親のエージェントがターンを終えた後も、サブエージェントのダイアログが残っている間は続く。2 つ目のダイアログが出ても `statusUpdatedAt` は変わらない（最初のダイアログの時刻のまま）。
- 承認を拒否したとき（「No」）と、ダイアログを Esc で閉じたときは、**Hook が 1 つも来ない**（`PermissionRequest` の後に何もない）。
- 親のエージェントは、バックグラウンドのサブエージェントを起動した直後に `Stop` する。その `Stop` が、サブエージェントの `PermissionRequest` より数十ミリ秒先に届くこともある。
- サブエージェントが終わると、`SubagentStop` の約 0.1 秒後に Claude Code が自動で短いターン（`UserPromptSubmit` → `Stop`）を始める。
- `Stop` の後には毎回、`SubagentStart` のない `SubagentStop` が届く（内部のエージェント。spec §3.2 の既知の動き）。
- `Notification(permission_prompt)` は、ダイアログが出てから約 6 秒後に届く。
- セッションファイルに `promptedAt`（数値）が増えていた。cc-ran は知らない項目を無視するので影響はない。

**cc-ran の修正（`ad3da7b`、spec §3.2 を変更）：** `waiting` を読み、閉じたダイアログを `idle` に、残っているダイアログを `needs_permission` に補正する。サブエージェントの承認待ちは、親の `Stop` と入力では解除しない。

**E2E スクリプトの誤りで、間違って見えていたこと：**

- 手順 5 が 14〜15 秒かかるように見えていた：スクリプトが、あいさつのターン（と前の手順のターン）の `working` を手順 5 のものと取り違えていた。実際は約 3 秒で、規則どおり。
- 手順 10 の判定：最後の記録だけを「回答の後」として除いていたため、正しい動きを NG にしたり、手順 6 の残りで見かけだけ OK にしたりしていた。「ファイルが `waiting` の間は `needs_permission`」で判定するように直した。

**まだのこと：** `/plugin marketplace add sabiz/cc-ran`（GitHub の経路）と Release の zip からの導入、Mac での確認（Task 10 Step 5、`procStart` の形式を含む）。`cc-ran doctor` の時刻が UTC で出る件も未定のまま。
