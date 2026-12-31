# cc-ran daemon の停止・再起動と設定の読み直し 実装計画

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans。各ステップに担当（**[Claude]** / **[User]**）を付けてある。**[User]** のステップでは必ず止まり、完了の連絡を受けてから再開する。GREEN を Claude に任された場合は、その範囲だけ **[User]** の実装を Claude が行う。

**Goal:** プロセスを殺さずに daemon を止めたり再起動したりでき、`config.json` の変更が再起動なしで反映されるようにする。

**Architecture:**
- 止める印は DB の `monitor_state.daemon_pid` を消すこと。daemon の heartbeat は `daemon_pid` が自分のときだけ成功するので、次の回に失敗し、今ある終了処理（checkpoint → close）で終わる。
- `cc-ran daemon stop` と `cc-ran daemon restart` は新しいファイル `commands/daemon_control.zig` に置く。設定の読み直しは `daemon/config_watch.zig` の `ConfigWatcher` に置く。
- UI は今までどおり DB を読むだけ。トレイの「daemon を再起動」は `cc-ran daemon restart` を起動する。

**Tech Stack:** Zig 0.17.1（監視側、SQLite は vendor）、.NET 10 と Avalonia 12.1.5（UI）、xUnit v3。

**Spec:** `docs/specs/2026-12-31-cc-ran-daemon-control-design.md`（この計画の元）、`docs/specs/2026-11-05-cc-ran-design.md` §1.2、§1.3、§5.1、§7.1

**ブランチ：** UI の洗練（`docs/plans/2026-12-30-cc-ran-ui-polish.md`）の最終レビューを終えてから、`cc-ran-02-ui` から `cc-ran-daemon-control` を切って行う（Task 5 が `TrayController` を変えるため）。

## Global Constraints

- 監視側の終了コードは 0 と 1 だけ。2 は使わない（Hook の exit 2 は Claude Code をブロックするため）。
- 文言は日本語。成功は stdout、失敗は stderr に出す。
- DB のスキーマと公開 VIEW（contracts）は変えない。`monitor_state` の既存の列だけを使う。
- Hook の動きは変えない。止めたあとに Hook が届いたら daemon はまた起動する（今の仕様のまま）。
- UI から DB に書き込まない。
- 会話の本文、プロンプト、tool_input は保存しない。
- UI：Native AOT のまま、パッケージを足さない。`TreatWarningsAsErrors` のまま。
- 監視側のテストは `monitor/tests/` に置き、`build.zig` の一覧に登録する（`src/` の中には test ブロックを書かない）。

## 文言（すべてのタスクで共通）

| 場面 | 出力先 | 文言 |
|---|---|---|
| 止めた | stdout | `daemon を止めました。` |
| 動いていない（`stop`） | stdout | `daemon は動いていません。` |
| 止まらない | stderr | `daemon が止まりません（pid <pid>）。` |
| 起動し直した（`restart`） | stdout | `daemon を起動し直しました。` |
| 起動しない（`restart`） | stderr | `daemon が起動しません。` |
| 使い方 | stderr | `usage: cc-ran <hook|daemon [stop|restart]|status|doctor>` |

どれも行末に改行を 1 つ付ける。

## 待ち時間（すべてのタスクで共通）

- 止まるのを待つ上限と、起動を待つ上限は、どちらも 10 秒（設計メモ）。
- テストのために、環境変数 `CC_RAN_DAEMON_CONTROL_TIMEOUT_MS`（正の整数）で上限を変えられるようにする。ない、または読めない値なら 10 秒。

## 進め方（すべてのタスクで共通）

1. **[Claude]** テストを書き、必要ならスケルトン（`@panic("TODO")`、C# は `throw new NotImplementedException()`）を置く。
2. **[Claude]** テストを実行し、新しいテストが期待どおりに失敗することを確かめ、`test(RED): ...` でコミットする。
3. **[User]** 実装する。
4. **[Claude]** テストで GREEN を確かめ、`feat(...): ...` でコミットする（ユーザーがコミットした場合は確かめるだけ）。

監視側のテスト：`cd monitor; zig build test`。UI のテスト：`cd ui/avalonia; dotnet test`。

## Review Focus

設計メモが前提にしているのに、見落としやすい条件。テストは担当のタスクに入れてある。

1. **pid の使い回し**：記録された pid の daemon がすでに終わり、OS が同じ pid を別のプロセスに使っている。`stop` は開始時刻が違えば「終わった」とみなし、待ち続けない（Task 2 `cli daemon stop: a reused pid counts as gone`）。
2. **止めている間に Hook が新しい daemon を起動する**：`restart` の成功は「新しい heartbeat があり、`daemon_pid` が元の pid と違う」で判定する。元の daemon の最後の heartbeat を、起動の成功と取り違えない（Task 3 `cli daemon restart: a running daemon is replaced by a new one`）。
3. **同じ大きさで同じ秒に保存し直した `config.json`**：更新時刻の粒度に頼らず、中身で変更に気づく（Task 4 `config watch: a same-size edit is noticed`）。
4. **保存の途中などで `config.json` が一時的に読めない**：ファイルがないときだけ既定値に戻し、読めないだけのときは前の設定を使い続ける（Task 4 `config watch: an unreadable file keeps the previous config`）。
5. **`stop` を続けて 2 回実行する**：2 回目は「動いていません」で 0（Task 2 `cli daemon stop: a second stop finds nothing running`）。

---

### Task 1: 止める印（Store）

**Files:**
- 変更：`monitor/src/store.zig`
- テスト：`monitor/tests/store_test.zig`

**Interfaces:**
- Consumes：なし。
- Produces：
  - `pub const DaemonOwner = struct { pid: i64, proc_start: ?[]const u8 };`（`proc_start` は呼び出し側の arena で確保する）
  - `pub fn liveDaemon(self: *Store, arena: std.mem.Allocator, now: i64) !?DaemonOwner`：heartbeat があり、`now - daemon_heartbeat_at <= daemon_stale_ms` で、`daemon_pid` があれば、その pid と開始時刻。なければ null。
  - `pub fn requestDaemonStop(self: *Store, arena: std.mem.Allocator, now: i64) !?DaemonOwner`：1 つのトランザクションで `liveDaemon` と同じ判定をし、動いていれば `daemon_pid`、`daemon_proc_start`、`daemon_heartbeat_at` を NULL にして、元の持ち主を返す。動いていなければ何も書かずに null。

- [ ] **Step 1 [Claude]: テストを書く**
  - `store.requestDaemonStop: a live daemon is cleared and returned`：pid 4242、開始時刻 `"t0"`、heartbeat = now の状態で呼ぶ。戻り値が `{ 4242, "t0" }`。3 つの列が NULL。`v_monitor.daemon_alive` が 0。
  - `store.requestDaemonStop: the daemon's next heartbeat fails`：上の後、`heartbeat(4242, now + 2000)` が false。
  - `store.requestDaemonStop: a stale or missing heartbeat changes nothing`：heartbeat が `now - daemon_stale_ms - 1` のときと、NULL のときに null を返し、列は変わらない。
  - `store.requestDaemonStop: exactly daemon_stale_ms old still counts as live`（今の `tryAcquireDaemonLock` と同じ境界）。
  - `store.liveDaemon: it reports the owner without writing`：動いていれば持ち主を返し、列は変わらない。動いていなければ null。
- [ ] **Step 2 [Claude]: RED を確かめてコミットする**
  `cd monitor; zig build test`
  Expected：`liveDaemon` と `requestDaemonStop` のスケルトンの panic で、新しいテストが失敗する。
  コミット：`test(RED): store daemon stop request`
- [ ] **Step 3 [User]: 実装する**（判定は `tryAcquireDaemonLock` と同じ `now - at <= daemon_stale_ms`）
- [ ] **Step 4 [Claude]: GREEN を確かめる**（`cd monitor; zig build test` がすべて成功）

---

### Task 2: `cc-ran daemon stop`

**Files:**
- 作成：`monitor/src/commands/daemon_control.zig`
- 変更：`monitor/src/cli.zig`
- テスト：`monitor/tests/cli_daemon_control_test.zig`（`build.zig` に登録）、`monitor/tests/cli_support.zig`（必要なら補助を足す）

**Interfaces:**
- Consumes：Task 1 の `requestDaemonStop`、`DaemonOwner`。`platform.isAlive`、`platform.processStart`、`paths.dataDir`。
- Produces：
  - `pub fn stop(init: std.process.Init) u8`（`daemon_control.zig`）
  - `pub fn waitGone(io: std.Io, gpa: std.mem.Allocator, owner: DaemonOwner, timeout_ms: i64) bool`：プロセスが終わるか、開始時刻が `owner.proc_start` と違えば true。上限を過ぎたら false。Task 3 も使う。
  - `pub fn controlTimeoutMs(env: *const std.process.Environ.Map) i64`：`CC_RAN_DAEMON_CONTROL_TIMEOUT_MS`、既定 10_000。
  - `cli.zig`：`daemon` の次の引数が、なし → `daemon.run`、`stop` → `daemon_control.stop`、`restart` → `daemon_control.restart`（Task 2 ではスケルトン）、それ以外 → 使い方を出して 1。

- [ ] **Step 1 [Claude]: テストを書く**
  - `cli daemon stop: a running daemon exits cleanly`：daemon を起動（`daemon_max_runtime_ms = 20_000`）し、pid が記録されるのを待つ。`runCli(&.{ "daemon", "stop" })` が 0、stdout が `daemon を止めました。\n`、6 秒以内に返る。daemon の子プロセスが終了コード 0 で終わっている。WAL が 0 バイト（checkpoint された）。
  - `cli daemon stop: nothing running`：DB はあるが heartbeat がない。0、stdout が `daemon は動いていません。\n`。
  - `cli daemon stop: no database`：DB がない。0、stdout が `daemon は動いていません。\n`。DB を作らない。
  - `cli daemon stop: a second stop finds nothing running`：上の 1 つ目の後にもう一度実行すると、0 で `daemon は動いていません。\n`。
  - `cli daemon stop: a reused pid counts as gone`：`daemon_pid` にテストのプロセス自身の pid、`daemon_proc_start` に `"not-this-process"`、heartbeat = now を書く。0 で `daemon を止めました。\n`、1 秒以内に返る。
  - `cli daemon stop: a daemon that does not exit times out`：`daemon_pid` にテストのプロセス自身の pid と本当の開始時刻（`platform.processStart`）、heartbeat = now を書く。`CC_RAN_DAEMON_CONTROL_TIMEOUT_MS=1000` で実行すると 1、stderr が `daemon が止まりません（pid <その pid>）。\n`、3 秒以内に返る。
  - `cli daemon: an unknown daemon argument prints usage`：`daemon foo` が 1、stderr が使い方の文言。
  - `cli: usage lists daemon stop and restart`：引数なしの stderr が使い方の文言と一致する（今の `cli_status_test.zig` の `cli usage: no arguments prints the usage with every subcommand to stderr and exits 1` を、新しい文言に合わせて直す）。
- [ ] **Step 2 [Claude]: RED を確かめてコミットする**
  `cd monitor; zig build test`
  Expected：`stop` のスケルトンの panic（または使い方の違い）で、新しいテストが失敗する。
  コミット：`test(RED): cc-ran daemon stop`
- [ ] **Step 3 [User]: 実装する**（生存を待つ間隔は任せる。0.2 秒ごと、など）
- [ ] **Step 4 [Claude]: GREEN を確かめる**（`cd monitor; zig build test` がすべて成功）

---

### Task 3: `cc-ran daemon restart`

**Files:**
- 変更：`monitor/src/commands/daemon_control.zig`
- テスト：`monitor/tests/cli_daemon_control_test.zig`

**Interfaces:**
- Consumes：Task 1 の `liveDaemon`、`requestDaemonStop`。Task 2 の `waitGone`、`controlTimeoutMs`。Hook と同じ起動（`platform.spawnDetached(io, arena, &.{ exe, "daemon" }, data_dir)`。`exe` は `commands/hook.zig` と同じく `std.process.executablePathAlloc`）。
- Produces：`pub fn restart(init: std.process.Init) u8`。
  - 動いていれば止める。止まらなければ、起動せずに 1（stderr は Task 2 の「止まりません」）。
  - データディレクトリがなければ作る（daemon の作業ディレクトリのため）。
  - 起動したら、`liveDaemon` が「元の pid と違う持ち主」を返すまで待つ。返れば 0 で `daemon を起動し直しました。\n`。上限を過ぎたら 1 で `daemon が起動しません。\n`。

- [ ] **Step 1 [Claude]: テストを書く**
  - `cli daemon restart: a running daemon is replaced by a new one`：daemon を起動して pid を記録する。`runCli(&.{ "daemon", "restart" })` が 0、stdout が `daemon を起動し直しました。\n`。元の子プロセスは終わっている。`daemon_pid` が元と違い、`v_monitor.daemon_alive` が 1。（新しい daemon は `CC_RAN_DAEMON_MAX_RUNTIME_MS` を受け継いで自分で終わる。`Fixture.deinit` が終わるのを待つ。）
  - `cli daemon restart: it starts a daemon when none is running`：DB はあるが heartbeat がない。0、`daemon を起動し直しました。\n`、`daemon_alive` が 1。
  - `cli daemon restart: it starts a daemon when there is no database yet`：DB もデータディレクトリもない。0、`daemon_alive` が 1。
  - `cli daemon restart: a daemon that does not stop is not replaced`：Task 2 の「止まらない」と同じ準備で `CC_RAN_DAEMON_CONTROL_TIMEOUT_MS=1000`。1、stderr が `daemon が止まりません（pid <その pid>）。\n`。新しい daemon を起動していない（`daemon_pid` は NULL のまま）。
- [ ] **Step 2 [Claude]: RED を確かめてコミットする**
  `cd monitor; zig build test`
  Expected：`restart` のスケルトンの panic で、新しいテストが失敗する。
  コミット：`test(RED): cc-ran daemon restart`
- [ ] **Step 3 [User]: 実装する**
- [ ] **Step 4 [Claude]: GREEN を確かめる**（`cd monitor; zig build test` がすべて成功）

---

### Task 4: 設定の読み直し

**Files:**
- 作成：`monitor/src/daemon/config_watch.zig`
- 変更：`monitor/src/commands/daemon.zig`（`loadConfig` を `ConfigWatcher` に置き換える）
- テスト：`monitor/tests/config_watch_test.zig`（`build.zig` に登録）、`monitor/tests/cli_daemon_test.zig`

**Interfaces:**
- Consumes：`config.parse`（今のまま）。
- Produces：
  ```zig
  pub const ConfigWatcher = struct {
      /// 今の設定。refresh で入れ替わる。
      config: config_mod.Config,
      pub fn init(gpa: std.mem.Allocator, io: std.Io, path: []const u8) !ConfigWatcher,
      /// 中身が前回と違えば読み直して true。同じなら false。
      pub fn refresh(self: *ConfigWatcher, io: std.Io) !bool,
      pub fn deinit(self: *ConfigWatcher) void,
  };
  ```
  - 変更の見分け方は、中身のハッシュ（`std.hash.Wyhash`）。更新時刻の粒度に頼らない。読む上限は今の 1 MiB。
  - ファイルがない → 既定値（前回もなければ false）。読めない JSON と範囲の外の値 → `config.parse` のとおり（既定値）。
  - ファイルはあるが読めない（`FileNotFound` 以外のエラー）→ 前の設定のまま、false。
  - 設定のメモリは世代ごとの arena に置き、入れ替えたら古い arena を解放する。
  - daemon は tick の前に毎回 `refresh` を呼び、`ctx.config` に `&watcher.config` を渡す。`refresh` のエラーは無視して続ける。

- [ ] **Step 1 [Claude]: テストを書く**
  - `config watch: it starts with the file's values`：`{"endedGraceSeconds": 60}` → `ended_grace_ms` が 60_000。
  - `config watch: it starts with defaults when the file is missing`。
  - `config watch: an unchanged file is not reloaded`：`refresh` が false。
  - `config watch: an edit is noticed`：`{"endedGraceSeconds": 60}` → `{"endedGraceSeconds": 120}` で true、120_000。
  - `config watch: a same-size edit is noticed`：`{"endedGraceSeconds": 60}` → `{"endedGraceSeconds": 90}`（同じ長さ）を続けて書き、true、90_000。
  - `config watch: a removed file goes back to defaults`：true、300_000。
  - `config watch: broken JSON goes back to defaults`：true、300_000。
  - `config watch: an unreadable file keeps the previous config`：`config.json` を消して、同じ名前のディレクトリを作る。false、値は前のまま。
  - `config watch: reloading many times does not grow memory`：`std.testing.allocator` で 100 回入れ替えて、`deinit` の後にリークがない。
  - `cli daemon: a changed config.json applies without restart`：`ended` の行（`ended_at = now - 60_000`、`last_activity_at = now`、pid なし）を入れて daemon を起動する。3 秒後も行が残っている（既定は 300 秒）。`{"endedGraceSeconds": 30}` を書くと、5 秒以内に行が消える。
- [ ] **Step 2 [Claude]: RED を確かめてコミットする**
  `cd monitor; zig build test`
  Expected：`ConfigWatcher` のスケルトンの panic と、daemon が設定を読み直さないことで、新しいテストが失敗する。
  コミット：`test(RED): config reload`
- [ ] **Step 3 [User]: 実装する**
- [ ] **Step 4 [Claude]: GREEN を確かめる**（`cd monitor; zig build test` がすべて成功）

---

### Task 5: トレイの「daemon を再起動」と README

**Files:**
- 変更：`ui/avalonia/src/CcRan.Ui.Core/DaemonLauncher.cs`、`SessionListViewModel.cs`、`ui/avalonia/src/CcRan.Ui/TrayController.cs`、`README.md`
- テスト：`ui/avalonia/tests/CcRan.Ui.Core.Tests/DaemonLauncherTests.cs`、`SessionListViewModelTests.cs`、`ui/avalonia/tests/CcRan.Ui.Tests/TrayTests.cs`

**Interfaces:**
- Consumes：Task 3 の `cc-ran daemon restart`。
- Produces：
  - `DaemonLauncher.RestartArguments = "daemon restart"`、`bool TryRestart(out string? error)`。起動の仕方、作業ディレクトリ（データディレクトリ、なければ作る）、失敗の案内は `TryStart` と同じ。
  - `SessionListViewModel.RestartDaemonCommand`（launcher がなければ実行できない）。失敗は「daemon を起動」と同じく `LastError` に出し、同じ条件で消す。
  - トレイのメニュー：「一覧を開く」「daemon を起動」「daemon を再起動」「終了」。

- [ ] **Step 1 [Claude]: テストを書く**
  - `DaemonLauncherTests`：`TryRestart` が `cc-ran` を引数 `daemon restart`、作業ディレクトリ = データディレクトリで起動する。データディレクトリがなければ作る。失敗の `error` に、`TryStart` と同じ案内（cc-ran を置く場所と PATH）が入る。
  - `SessionListViewModelTests`：`RestartDaemonCommand` が launcher の `TryRestart` を呼ぶ。失敗は `LastError` に出て、daemon が動いていると読めたら消える。launcher がなければ実行できない。
  - `TrayTests`：メニューの見出しが `["一覧を開く", "daemon を起動", "daemon を再起動", "終了"]`。「daemon を再起動」の Command が `RestartDaemonCommand`。
- [ ] **Step 2 [Claude]: RED を確かめてコミットする**
  `cd ui/avalonia; dotnet test`
  Expected：`TryRestart` のスケルトンと、メニューの項目の違いで、新しいテストが失敗する。
  コミット：`test(RED): restart daemon from the tray`
- [ ] **Step 3 [User]: 実装する**
- [ ] **Step 4 [Claude]: README を直す**
  - 「daemon を止める」：`Stop-Process` と `pkill` を、`cc-ran daemon stop` に置き換える。再起動は `cc-ran daemon restart` かトレイの「daemon を再起動」。止めたあとに Hook が届くとまた起動すること、exe を差し替えるなら「止める → すぐ上書き」の順であることを書く。
  - 「設定」：`config.json` の変更は 2 秒ほどで反映され、再起動は要らないことを書く。
- [ ] **Step 5 [Claude]: GREEN を確かめてコミットする**（`dotnet test` がすべて成功）

---

## 最後の確認

- [ ] **[Claude]** `cd monitor; zig build test` と `cd ui/avalonia; dotnet test` がすべて成功し、警告がない。
- [ ] **[User]** E2E（Windows）。新しい `cc-ran.exe` を置いてから行う（置く前に、古い daemon を `Stop-Process -Name cc-ran` で止める。これが最後の手動の停止になる）。
  1. Claude Code のセッションを 1 つ動かし、`cc-ran doctor` が `daemon: 動作中`。
  2. `cc-ran daemon stop` → `daemon を止めました。`、すぐに `cc-ran doctor` が `daemon: 停止中`。
  3. `cc-ran daemon restart` → `daemon を起動し直しました。`、`doctor` が `daemon: 動作中`。
  4. `config.json` のしきい値（`thresholds.warn`）を下げると、数秒で一覧のコンテキストの色が変わる。
  5. トレイの「daemon を再起動」で、監視停止中のバナーが出ないまま（または一瞬で消えて）動作中に戻る。
- [ ] **[Claude]** 指摘があれば、テストで再現してから直す（RED → GREEN）。
- [ ] **[Claude]** ブランチ全体のレビュー（新しいレビュアー、最も高性能なモデル）。
