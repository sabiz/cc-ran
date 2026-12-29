# db-seeds

UI のテストで使う DB の状態です。`contracts/schema/001_init.sql` の後に流す SQL で、1 ファイルが 1 つの状態です。UI のテストでは `TestDb.Create("<名前>")` で使います（`ui/avalonia/tests/CcRan.Ui.Core.Tests/TestDb.cs`）。

| ファイル | 状態 |
|---|---|
| `one-of-each.sql` | 7 つの `attention` を 1 行ずつ。`sort_rank` は要対応度の高い順 |
| `context-levels.sql` | コンテキストの段階 `ok`、`warn`、`critical`、`unknown` と、`fallback`（推定）、使用率が 1.0 を超える行 |
| `empty.sql` | セッションなし。`hooks_seen = 1`、heartbeat あり |
| `no-hooks.sql` | `hooks_seen = 0`、heartbeat なし（プラグイン未導入） |
| `daemon-dead.sql` | heartbeat が古い（監視停止中） |
| `contract-2.sql` | `contract_version = '2.0'`（バージョン不一致） |
| `japanese-long.sql` | 日本語の `display_name` と、長い `cwd` |

- `daemon_alive` は SQLite の今の時刻と heartbeat から計算されるので、seed の heartbeat は固定の値です。生きている daemon が必要なテストは、`TestDb.WithFreshHeartbeat()` で heartbeat を今にします。
- 時刻は UTC の epoch ミリ秒です（1800000000000 は 2027-01-15 08:00:00 UTC）。
- 人が画面で確かめるときは、`sqlite3` で `001_init.sql` とこれらを流した DB を作り、`CC_RAN_HOME` でそのディレクトリを指定します。
