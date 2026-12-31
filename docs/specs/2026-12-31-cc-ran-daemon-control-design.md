# cc-ran daemon の停止・再起動と設定の読み直し（設計メモ）

元の設計：`docs/specs/2026-11-05-cc-ran-design.md`（§1.2 サブコマンド、§1.3 daemon、§5.1 config.json、§7.1 UI）

## 目的

- 今は daemon を止めるのに、プロセスを殺すしかない（README の `Stop-Process -Name cc-ran`、`pkill`）。殺すと、終了時の後片付け（WAL の checkpoint）が飛ばされる。ユーザーの評価は「プロセスを殺さないと再起動できないのは微妙」。
- 再起動が要る主な場面は 2 つ。
  - `config.json` を変えたとき（daemon は起動時に 1 回しか読まない）。
  - `cc-ran.exe` を差し替えるとき（動いている間は「使用中」で上書きできない）。

## やること

1. `cc-ran daemon stop`：動いている daemon に、自分で終わるよう頼み、終わるまで待つ。
2. `cc-ran daemon restart`：止めてから、起動し直す。
3. daemon が `config.json` の変更に気づいて読み直す。設定を変えても再起動が要らなくなる。
4. UI のトレイのメニューに「daemon を再起動」を足す。
5. README の「daemon を止める」を、`cc-ran daemon stop` に書き換える。

やらないこと：
- 止めたあとに Hook が届いたら、daemon はまた起動する（今の仕様のまま）。止めたままにする仕組みは作らない。
- UI から DB に書き込むことはしない。UI は今までどおり公開 VIEW を読むだけで、止める・起動するは `cc-ran` のコマンドに頼む。

## 進め方の候補

| 案 | 内容 | 判断 |
|---|---|---|
| **A. DB の印で止める** | `stop` が `monitor_state` の `daemon_pid` を消す。daemon の heartbeat は `daemon_pid` が自分のときだけ成功するので、次の回（2 秒以内）に失敗し、今ある終了処理（checkpoint → close）を通って終わる | **採用**（ユーザーの選択）。殺さない、後片付けをする、Windows と macOS で同じ作り、新しい通信路が要らない |
| B. 専用の通信路 | 名前付きパイプ（Windows）、シグナル（macOS） | 不採用。OS ごとに別の作りで、手間が大きい |
| 設定の読み直し | daemon が `config.json` の変更に気づいて読み直す | **採用**（ユーザーの選択）。A と組み合わせる |

## 設計

### `cc-ran daemon stop`

- DB がなければ「daemon は動いていません。」と出して 0 で終わる。DB は作らない。
- 1 つのトランザクションで、`monitor_state` の `daemon_pid`、`daemon_proc_start`、`daemon_heartbeat_at` を読む。
  - heartbeat がない、または `daemon_stale_ms` より古ければ「daemon は動いていません。」で 0。
  - それ以外は、3 つの列を NULL にしてコミットする（止める印）。
- その後、元の pid のプロセスが終わるまで待つ。生存の確かめ方は、今の `platform.isAlive` と `platform.processStart`（pid の使い回しを開始時刻で見分ける）。
  - 待つ上限は 10 秒（tick の間隔 2 秒と、tick が DB の busy で遅れる分の余裕）。
  - 終わったら「daemon を止めました。」で 0。
  - 上限を過ぎたら「daemon が止まりません（pid N）。」で 1。
- 列を NULL にした時点で、UI と `doctor` は「停止中」と表示する。プロセスが終わるのは、その最大 2 秒ほど後。

### `cc-ran daemon restart`

- `stop` と同じ手順で止める。止まらなければ、起動せずに 1 で終わる。
- 止まったら、Hook と同じ方法（`platform.spawnDetached`、`daemon` の引数、作業ディレクトリはデータディレクトリ）で起動する。
- 新しい heartbeat が DB に書かれるまで、最大 10 秒待つ。書かれたら「daemon を起動し直しました。」で 0。書かれなければ「daemon が起動しません。」で 1。
- daemon が動いていなかったときは、止める手順を飛ばして起動だけする（「起動し直しました」と同じ扱い）。

### 引数

- `cc-ran daemon`（引数なし）は、今までどおり daemon として動く。Hook はこの形で起動する。
- `cc-ran daemon stop`、`cc-ran daemon restart` を足す。それ以外の引数は、使い方を stderr に出して 1。2 は使わない（今の決まり）。
- 使い方の表示に `daemon stop` と `daemon restart` を載せる。

### 止める印と、ほかの daemon の関係

- 止める印を付けたあと、元の daemon が終わる前に Hook が届くと、新しい daemon が起動してロックを取ることがある（heartbeat が NULL なので取れる）。このとき元の daemon は、次の heartbeat で pid が違うことに気づいて終わる。2 つが同時に tick するのは最大 2 秒ほどで、今のロックを奪われたときの動きと同じ。
- `restart` は、止まるのを待ってから起動するので、自分では 2 つ並べない。

### 設定の読み直し

- daemon は tick のたびに `config.json` の更新時刻と大きさを確かめ、前回と違えば読み直す。
- ファイルがなくなったら既定値に戻す。読めない JSON と範囲の外の値は、起動時と同じ扱い（既定値。§5.1）。
- 読み直した設定は、次の tick から使う（しきい値、`endedGraceSeconds`、`models`）。
- 古い設定のメモリは、読み直したときに解放する（daemon は何日も動くので、変更のたびにメモリを増やさない）。

### UI

- トレイのメニューを「一覧を開く」「daemon を起動」「daemon を再起動」「終了」にする。
- 「daemon を再起動」は `cc-ran daemon restart` を、「daemon を起動」と同じ方法（作業ディレクトリはデータディレクトリ、ウィンドウを出さない、終了を待たない）で起動する。
- 起動に失敗したら（`cc-ran` が PATH にないなど）、「daemon を起動」と同じく、一覧のエラー表示に理由と案内を出す。
- 再起動の結果は、heartbeat の表示（監視停止中のバナー）で見える。UI は `restart` の終了コードを待たない。

## 制約

- 監視側：Zig 0.17.1。終了コードは 0 と 1 だけ。stdout と stderr の文言は日本語。Hook の動きは変えない。
- DB のスキーマと公開 VIEW（contracts）は変えない。`monitor_state` の既存の列だけを使う。
- 会話の本文、プロンプト、tool_input は保存しない（今までどおり）。
- UI：Native AOT のまま、パッケージを足さない。`TreatWarningsAsErrors` のまま。

## 作る人に任せること

- 生存を待つ間隔（0.2 秒ごと、など）。
- 設定の変更の見分け方の細部（更新時刻と大きさのほかに、中身のハッシュを使うか）。
- `stop` と `restart` の処理を、`commands/daemon.zig` に置くか、別のファイルに分けるか。

## 確かめ方

- 監視側：`zig build test`。止める印で daemon のループが終わること、`stop` の待ち方と終了コード、`restart` の起動、設定の読み直し（変更、削除、壊れた JSON）。
- UI：`dotnet test`。トレイのメニューの項目と、「daemon を再起動」が `cc-ran daemon restart` を起動すること。
- E2E（ユーザー）：Windows で、`cc-ran daemon stop` → `doctor` が停止中、`restart` → 動作中、`config.json` のしきい値を変えると一覧の色が変わる、トレイの「daemon を再起動」。
