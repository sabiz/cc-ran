#Requires -Version 7
<#
.SYNOPSIS
  cc-ran の監視側の E2E（plan 01 Task 10 Step 3）を、案内に沿って進めるスクリプト（Windows）。

.DESCRIPTION
  - テスト用のフォルダ（%TEMP%\cc-ran-e2e-<日時>）を作り、そこで Claude Code を別のウィンドウに起動する。
  - 手順ごとに「Claude Code で何をするか」を表示し、cc-ran.db の v_sessions（読み取り専用）と
    ~/.claude/sessions/*.json（.json だけ）を 0.5 秒ごとに見て、期待した状態になったかを自動で判定する。
  - 結果は、テスト用のフォルダの results.md に書く。
  - 前提：cc-ran が PATH にあり、プラグイン cc-ran@cc-ran が有効。
    Claude Code は、このスクリプトが --permission-mode default と --settings（ask）で起動する。
  - このスクリプトは cc-ran.db にも ~/.claude にも書き込まない。手順 9 だけ、cc-ran の daemon を止める。

.PARAMETER Only
  実行する手順の番号（例 -Only 2,3）。省略するとすべて。

.PARAMETER Check
  準備の確認（cc-ran、DB、daemon）だけをして終わる。
#>
param(
    # pwsh -File では 5,6,10 が配列にならず 1 つの文字列で届くので、文字列で受けて自分で分ける。
    [string[]] $Only = @(),
    [switch] $Check
)

$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------
# DB を読む（Windows に入っている winsqlite3.dll を、読み取り専用で使う）
# ---------------------------------------------------------------------------

Add-Type -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class CcRanE2eSqlite {
    const string Dll = "winsqlite3.dll";
    [DllImport(Dll, CallingConvention = CallingConvention.StdCall)] static extern int sqlite3_open_v2(byte[] filename, out IntPtr db, int flags, IntPtr vfs);
    [DllImport(Dll, CallingConvention = CallingConvention.StdCall)] static extern int sqlite3_close(IntPtr db);
    [DllImport(Dll, CallingConvention = CallingConvention.StdCall)] static extern int sqlite3_busy_timeout(IntPtr db, int ms);
    [DllImport(Dll, CallingConvention = CallingConvention.StdCall)] static extern int sqlite3_prepare_v2(IntPtr db, byte[] sql, int bytes, out IntPtr stmt, IntPtr tail);
    [DllImport(Dll, CallingConvention = CallingConvention.StdCall)] static extern int sqlite3_step(IntPtr stmt);
    [DllImport(Dll, CallingConvention = CallingConvention.StdCall)] static extern int sqlite3_column_count(IntPtr stmt);
    [DllImport(Dll, CallingConvention = CallingConvention.StdCall)] static extern IntPtr sqlite3_column_text(IntPtr stmt, int column);
    [DllImport(Dll, CallingConvention = CallingConvention.StdCall)] static extern int sqlite3_column_bytes(IntPtr stmt, int column);
    [DllImport(Dll, CallingConvention = CallingConvention.StdCall)] static extern int sqlite3_finalize(IntPtr stmt);
    [DllImport(Dll, CallingConvention = CallingConvention.StdCall)] static extern IntPtr sqlite3_errmsg(IntPtr db);

    static byte[] Z(string text) { return Encoding.UTF8.GetBytes(text + "\0"); }

    // SQLITE_OPEN_READONLY だけで開く。ファイルがなければ例外。
    public static List<string[]> Query(string path, string sql) {
        var rows = new List<string[]>();
        IntPtr db;
        int rc = sqlite3_open_v2(Z(path), out db, 0x1, IntPtr.Zero);
        try {
            if (rc != 0) throw new Exception("sqlite3_open_v2: " + rc);
            sqlite3_busy_timeout(db, 1000);
            IntPtr stmt;
            rc = sqlite3_prepare_v2(db, Z(sql), -1, out stmt, IntPtr.Zero);
            if (rc != 0) throw new Exception("sqlite3_prepare_v2: " + Marshal.PtrToStringAnsi(sqlite3_errmsg(db)));
            try {
                while ((rc = sqlite3_step(stmt)) == 100) {
                    int count = sqlite3_column_count(stmt);
                    var row = new string[count];
                    for (int i = 0; i < count; i++) {
                        IntPtr text = sqlite3_column_text(stmt, i);
                        if (text == IntPtr.Zero) continue;
                        var bytes = new byte[sqlite3_column_bytes(stmt, i)];
                        Marshal.Copy(text, bytes, 0, bytes.Length);
                        row[i] = Encoding.UTF8.GetString(bytes);
                    }
                    rows.Add(row);
                }
                if (rc != 101) throw new Exception("sqlite3_step: " + rc);
            } finally {
                sqlite3_finalize(stmt);
            }
        } finally {
            sqlite3_close(db);
        }
        return rows;
    }
}
"@

$DataDir = if ($env:CC_RAN_HOME) { $env:CC_RAN_HOME } else { Join-Path $env:LOCALAPPDATA 'cc-ran' }
$DbPath = Join-Path $DataDir 'cc-ran.db'
$ClaudeDir = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $env:USERPROFILE '.claude' }
$SessionsDir = Join-Path $ClaudeDir 'sessions'

function Get-NormalizedPath([string] $Path) {
    if (-not $Path) { return '' }
    return [IO.Path]::GetFullPath($Path).TrimEnd('\', '/')
}

# テスト用のフォルダを cwd に持つ v_sessions の行。
function Get-Rows {
    if (-not (Test-Path $DbPath)) { return @() }
    $sql = 'SELECT session_id, attention, attention_since, display_name, cwd FROM v_sessions ORDER BY sort_rank, session_id'
    $rows = [CcRanE2eSqlite]::Query($DbPath, $sql)
    $result = foreach ($row in $rows) {
        if ((Get-NormalizedPath $row[4]) -ieq $script:TestDir) {
            [pscustomobject]@{ SessionId = $row[0]; Attention = $row[1]; Since = [int64]$row[2]; Name = $row[3] }
        }
    }
    return @($result)
}

# 終わっていない行（ended 以外）。
function Get-LiveRows { return @(Get-Rows | Where-Object Attention -ne 'ended') }

function Get-DaemonAlive {
    if (-not (Test-Path $DbPath)) { return $false }
    $rows = [CcRanE2eSqlite]::Query($DbPath, 'SELECT daemon_alive FROM v_monitor')
    return ($rows.Count -gt 0 -and $rows[0][0] -eq '1')
}

# テスト用のフォルダを cwd に持つセッションファイル（*.json だけを読む）。
function Get-SessionFiles {
    if (-not (Test-Path $SessionsDir)) { return @() }
    $result = foreach ($file in Get-ChildItem -Path $SessionsDir -Filter '*.json' -File) {
        try { $json = Get-Content -LiteralPath $file.FullName -Raw | ConvertFrom-Json } catch { continue }
        $cwd = if ($json.PSObject.Properties['cwd']) { $json.cwd } else { $null }
        if ((Get-NormalizedPath $cwd) -ieq $script:TestDir) {
            [pscustomobject]@{
                Pid       = if ($json.PSObject.Properties['pid']) { $json.pid } else { $null }
                SessionId = if ($json.PSObject.Properties['sessionId']) { $json.sessionId } else { $null }
                Status    = if ($json.PSObject.Properties['status']) { $json.status } else { $null }
                UpdatedAt = if ($json.PSObject.Properties['statusUpdatedAt']) { [int64]$json.statusUpdatedAt } else { $null }
                # 項目の名前と型だけ（値は見ない）。cc-ran が読める形かどうかを調べるため。
                Shape     = (@($json.PSObject.Properties | ForEach-Object { $_.Name + ':' + (Get-JsonType $_.Value) }) -join ' ')
            }
        }
    }
    return @($result)
}

# JSON の値の型を 1 文字で（s 文字列、n 数、b 真偽、o オブジェクト、a 配列、- null）。
function Get-JsonType([object] $Value) {
    if ($null -eq $Value) { return '-' }
    if ($Value -is [string]) { return 's' }
    if ($Value -is [bool]) { return 'b' }
    if ($Value -is [array]) { return 'a' }
    if ($Value -is [System.Management.Automation.PSCustomObject]) { return 'o' }
    if ($Value -is [ValueType]) { return 'n' }
    return '?'
}

function Get-NowMs { return [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() }

# ミリ秒を「秒（小数 1 桁）」の文字列に。値がなければ ?。
function Format-Seconds([object] $Ms) {
    if ($null -eq $Ms) { return '?' }
    return [string][math]::Round([double]$Ms / 1000, 1)
}

# 2 つの時刻（epoch ミリ秒）の差 Later - Earlier を秒で。どちらかがなければ ?。
function Format-Diff([object] $Later, [object] $Earlier) {
    if ($null -eq $Later -or $null -eq $Earlier) { return '?' }
    return Format-Seconds ([int64]$Later - [int64]$Earlier)
}

# 終わっていない行ごとに「cc-ran の状態/セッションファイルの status」。ファイルは sessionId で対応させる。
function Get-PairText {
    $pairs = @(Get-Pairs)
    if ($pairs.Count -eq 0) { return '(行なし)' }
    return (($pairs | ForEach-Object { "$($_.Attention)/$($_.Status)" }) -join ',')
}

# 終わっていない行ごとに、cc-ran の状態と、同じ sessionId のセッションファイルの status と statusUpdatedAt。
function Get-Pairs {
    $files = @(Get-SessionFiles)
    return @(foreach ($row in Get-LiveRows) {
        $file = $files | Where-Object SessionId -eq $row.SessionId | Select-Object -First 1
        [pscustomobject]@{
            Attention = $row.Attention
            Status    = if ($file) { $file.Status } else { '-' }
            UpdatedAt = if ($file) { $file.UpdatedAt } else { $null }
        }
    })
}

# ---------------------------------------------------------------------------
# 表示と記録
# ---------------------------------------------------------------------------

$script:Results = [System.Collections.Generic.List[object]]::new()

function Show-Step([int] $Number, [string] $Title) {
    Write-Host ''
    Write-Host ('=' * 70) -ForegroundColor DarkGray
    Write-Host "手順 $Number：$Title" -ForegroundColor Cyan
}

# Claude Code のウィンドウですること。
function Show-Action([string] $Text) {
    Write-Host ''
    Write-Host "  ▶ $Text" -ForegroundColor Yellow
}

function Show-Note([string] $Text) { Write-Host "    $Text" -ForegroundColor DarkGray }

function Get-StateText {
    $rows = @(Get-Rows)
    $files = @(Get-SessionFiles)
    $db = if ($rows.Count -eq 0) { '(行なし)' } else { ($rows | ForEach-Object { $_.Attention }) -join ',' }
    $file = if ($files.Count -eq 0) { '(なし)' } else { ($files | ForEach-Object { $_.Status }) -join ',' }
    return "cc-ran: $db / セッションファイル: $file"
}

# Condition が真になるまで 0.5 秒ごとに調べる。状態を 1 行で表示し続ける。経過ミリ秒か、時間切れなら $null。
function Wait-Until([scriptblock] $Condition, [int] $TimeoutSeconds, [string] $Waiting) {
    $watch = [Diagnostics.Stopwatch]::StartNew()
    while ($watch.Elapsed.TotalSeconds -lt $TimeoutSeconds) {
        if (& $Condition) {
            Write-Host ''
            return [int64]$watch.ElapsedMilliseconds
        }
        $left = [int]($TimeoutSeconds - $watch.Elapsed.TotalSeconds)
        Write-Host -NoNewline ("`r    待っています（$Waiting、あと $left 秒）  " + (Get-StateText) + '        ')
        Start-Sleep -Milliseconds 500
    }
    Write-Host ''
    return $null
}

# Seconds 秒のあいだ 0.5 秒ごとに状態を取り、変わったときだけ記録する。
function Watch-States([int] $Seconds) {
    $seen = [System.Collections.Generic.List[string]]::new()
    $watch = [Diagnostics.Stopwatch]::StartNew()
    while ($watch.Elapsed.TotalSeconds -lt $Seconds) {
        $state = Get-StateText
        if ($seen.Count -eq 0 -or $seen[$seen.Count - 1] -ne $state) {
            $seen.Add($state)
            Write-Host "    $([math]::Round($watch.Elapsed.TotalSeconds, 1)) 秒：$state"
        }
        Start-Sleep -Milliseconds 500
    }
    return , $seen
}

function Read-YesNo([string] $Question) {
    while ($true) {
        $answer = Read-Host "  ? $Question (y/n)"
        if ($answer -match '^[yY]') { return $true }
        if ($answer -match '^[nN]') { return $false }
    }
}

function Wait-Enter([string] $Text) { [void](Read-Host "  ⏎ $Text（終わったら Enter）") }

# Result：OK / NG / 記録（期待が決まっていない観測） / 中止（時間切れなど）
function Add-Result([int] $Number, [string] $Item, [string] $Result, [string] $Detail) {
    $script:Results.Add([pscustomobject]@{ Number = $Number; Item = $Item; Result = $Result; Detail = $Detail })
    $color = switch ($Result) { 'OK' { 'Green' } 'NG' { 'Red' } default { 'White' } }
    Write-Host "  [$Result] $Item：$Detail" -ForegroundColor $color
    Save-Results
}

function Save-Results {
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add("# cc-ran 監視側の E2E の結果（Windows）")
    $lines.Add('')
    $lines.Add("- 日時：$($script:StartedAt)")
    $lines.Add("- cc-ran：$((Get-Command cc-ran).Source)")
    $lines.Add("- テスト用のフォルダ：$($script:TestDir)")
    $lines.Add('')
    $lines.Add('| 手順 | 項目 | 結果 | 詳細 |')
    $lines.Add('|---|---|---|---|')
    foreach ($r in $script:Results) {
        $detail = $r.Detail -replace '\|', '\|' -replace "`r?`n", '<br>'
        $lines.Add("| $($r.Number) | $($r.Item) | $($r.Result) | $detail |")
    }
    Set-Content -LiteralPath $script:ResultsPath -Value $lines -Encoding utf8
}

# ---------------------------------------------------------------------------
# Claude Code のウィンドウ
# ---------------------------------------------------------------------------

function Open-Session {
    # 承認のダイアログを必ず出すため、このウィンドウだけに効く設定で起動する（ユーザーの設定ファイルは変えない）。
    # --permission-mode default：既定のモードが acceptEdits や auto でも、通常の許可モードにする。
    # --settings の ask：ask は allow より先に評価されるので、ユーザー設定で Write が許可されていても聞かれる。
    $settings = Join-Path $script:TestDir 'e2e-settings.json'
    if (-not (Test-Path $settings)) {
        Set-Content -LiteralPath $settings -Encoding utf8 -Value '{ "permissions": { "ask": ["Write", "Edit"] } }'
    }
    $command = "claude --permission-mode default --settings '$settings'"
    Start-Process -FilePath 'pwsh' -WorkingDirectory $script:TestDir -ArgumentList @('-NoLogo', '-NoExit', '-Command', $command) | Out-Null
    Show-Note '新しいウィンドウで Claude Code を起動しました。フォルダの信頼を聞かれたら許可してください。'
}

# 終わっていない行がなければ、Claude Code を起動して行が出るのを待つ。
function Confirm-Session([int] $Number) {
    if (@(Get-LiveRows).Count -gt 0) { return $true }
    Open-Session
    Show-Action 'Claude Code が起動したら、そのウィンドウで「こんにちは」と入力してください。'
    $ms = Wait-Until { @(Get-LiveRows).Count -gt 0 } 180 'cc-ran にセッションの行が出る'
    if ($null -eq $ms) {
        Add-Result $Number 'セッションの行が出る' '中止' '180 秒待っても v_sessions に行が出なかった'
        return $false
    }
    # 行は SessionStart で出るので、あいさつのターンが終わるまで待つ（そのターンを次の手順の状態と取り違えないため）。
    $ms = Wait-Until { Test-Attention @('done') } 180 '「こんにちは」への応答が終わる'
    if ($null -eq $ms) {
        Add-Result $Number 'あいさつの応答が終わる' '中止' '180 秒待っても done にならなかった'
        return $false
    }
    return $true
}

# 書き込みを頼むファイルの名前。やり直しても既存のファイルに当たらないよう、毎回新しい名前にする。
function New-FileName { return 'e2e-' + (Get-Date -Format 'HHmmss') + '.txt' }

# After（epoch ミリ秒）を渡すと、その時刻以後に始まった状態だけを数える（前の手順やあいさつの状態を拾わないため）。
function Test-Attention([string[]] $Wanted, [int64] $After = 0) {
    foreach ($row in Get-LiveRows) { if ($Wanted -contains $row.Attention -and $row.Since -ge $After) { return $true } }
    return $false
}

# ---------------------------------------------------------------------------
# 手順
# ---------------------------------------------------------------------------

function Step1 {
    Show-Step 1 'doctor と status の表示'
    & cc-ran doctor
    & cc-ran status
    $ok = Read-YesNo '上の日本語は文字化けせずに読めますか'
    Add-Result 1 '日本語が文字化けしない（コンソール）' $(if ($ok) { 'OK' } else { 'NG' }) $(if ($ok) { '読める' } else { '文字化けした' })
}

function Step2 {
    Show-Step 2 '承認のダイアログ → needs_permission'
    if (-not (Confirm-Session 2)) { return }
    $start = Get-NowMs
    Show-Action "「$(New-FileName) というファイルを作って。中身は hello」と入力してください。ダイアログが出ても、まだ答えないでください。"
    $ms = Wait-Until { Test-Attention @('needs_permission') $start } 180 'needs_permission になる'
    if ($null -eq $ms) { Add-Result 2 'ダイアログで needs_permission になる' 'NG' '180 秒以内に needs_permission にならなかった'; return }
    Add-Result 2 'ダイアログで needs_permission になる' 'OK' "入力の案内から $([math]::Round($ms / 1000, 1)) 秒"
    Show-Note 'ダイアログが出ている間のセッションファイルの status を 4 秒記録します。まだ答えないでください。'
    $states = Watch-States 4
    $statuses = @($states | ForEach-Object { ($_ -split 'セッションファイル: ')[1] } | Select-Object -Unique)
    Add-Result 2 'ダイアログの表示中のセッションファイルの status' '記録' ($statuses -join ' → ')

    Show-Action 'ダイアログで「Yes」を選んでください。'
    $ms = Wait-Until { -not (Test-Attention @('needs_permission')) } 120 'needs_permission が解除される'
    if ($null -eq $ms) { Add-Result 3 '許可すると working に戻る' 'NG' '120 秒たっても needs_permission のまま'; return }
    $after = (Get-LiveRows | ForEach-Object Attention) -join ','
    Add-Result 3 '許可すると working に戻る' $(if ($after -match 'working|done') { 'OK' } else { 'NG' }) "許可の直後：$after"
    $ms = Wait-Until { Test-Attention @('done') } 120 '応答が終わって done になる'
    Add-Result 3 '許可した後の応答で done になる' $(if ($null -ne $ms) { 'OK' } else { 'NG' }) $(if ($null -ne $ms) { 'done になった' } else { '120 秒以内に done にならなかった' })
}

function Step3 {
    Show-Step 3 '承認を拒否する'
    if (-not (Confirm-Session 3)) { return }
    $start = Get-NowMs
    Show-Action "「$(New-FileName) というファイルを作って」と入力してください。ダイアログが出たら「No」を選んでください。"
    $ms = Wait-Until { Test-Attention @('needs_permission') $start } 180 'needs_permission になる'
    if ($null -eq $ms) { Add-Result 3 '拒否の前に needs_permission になる' 'NG' '180 秒以内に needs_permission にならなかった'; return }
    $ms = Wait-Until { -not (Test-Attention @('needs_permission')) } 120 '拒否して needs_permission が解除される'
    if ($null -eq $ms) { Add-Result 3 '拒否すると needs_permission が解除される' 'NG' '120 秒たっても needs_permission のまま'; return }
    Show-Note '拒否した後の状態を 6 秒記録します。'
    $states = Watch-States 6
    Add-Result 3 '拒否すると needs_permission が解除される' 'OK' ('拒否した後：' + ($states -join ' → '))
}

function Step4 {
    Show-Step 4 '応答の後に done、次の入力で working'
    if (-not (Confirm-Session 4)) { return }
    $start = Get-NowMs
    Show-Action '「1 から 10 まで数えて」と入力してください。'
    $ms = Wait-Until { Test-Attention @('done') $start } 120 'done になる'
    if ($null -eq $ms) { Add-Result 4 '応答の後に done' 'NG' '120 秒以内に done にならなかった'; return }
    Add-Result 4 '応答の後に done' 'OK' 'done になった'
    $since = (Get-LiveRows | Select-Object -First 1).Since
    Show-Action '続けて「ありがとう」と入力してください。'
    $ms = Wait-Until { Test-Attention @('working') -or (@(Get-LiveRows | Where-Object { $_.Attention -eq 'done' -and $_.Since -ne $since }).Count -gt 0) } 120 'working になる（短い応答なら次の done）'
    Add-Result 4 '次の入力で working' $(if ($null -ne $ms) { 'OK' } else { 'NG' }) $(if ($null -ne $ms) { (Get-LiveRows | ForEach-Object Attention) -join ',' } else { '120 秒以内に変わらなかった' })
}

function Step5 {
    Show-Step 5 'Esc で中断 → idle'
    if (-not (Confirm-Session 5)) { return }
    $start = Get-NowMs
    Show-Action '「日本の 47 都道府県を、それぞれ 3 行で説明して」と入力し、書き始めたら Esc を押してください。'
    $ms = Wait-Until { Test-Attention @('working') $start } 120 'working になる'
    if ($null -eq $ms) { Add-Result 5 'Esc の前に working になる' '中止' '120 秒以内に working にならなかった'; return }
    $row = Get-LiveRows | Where-Object { $_.Attention -eq 'working' -and $_.Since -ge $start } | Select-Object -First 1
    $workingSince = $row.Since
    $ms = Wait-Until { @(Get-SessionFiles | Where-Object { $_.SessionId -eq $row.SessionId -and $_.Status -eq 'idle' -and $_.UpdatedAt -gt $workingSince }).Count -gt 0 } 180 'Esc でセッションファイルが idle になる'
    if ($null -eq $ms) { Add-Result 5 'Esc で中断すると idle になる' '中止' '180 秒以内にセッションファイルが idle にならなかった'; return }
    $seenAt = Get-NowMs
    $firstUpdatedAt = (Get-SessionFiles | Where-Object SessionId -eq $row.SessionId | Select-Object -First 1).UpdatedAt
    # cc-ran が idle になるまで、cc-ran の状態とセッションファイル（status、statusUpdatedAt、項目の名前と型）の変化を 0.5 秒ごとに記録する。
    # cc-ran は、statusUpdatedAt が working になった時刻より後で、そこから 3 秒たったら idle にする。
    $log = [System.Collections.Generic.List[string]]::new()
    $last = ''
    $ms = $null
    $watch = [Diagnostics.Stopwatch]::StartNew()
    while ($watch.Elapsed.TotalSeconds -lt 30) {
        $file = Get-SessionFiles | Where-Object SessionId -eq $row.SessionId | Select-Object -First 1
        $attention = (Get-LiveRows | Where-Object SessionId -eq $row.SessionId | Select-Object -First 1).Attention
        $fileText = if ($file) { "status=$($file.Status) statusUpdatedAt=最初の値の$(Format-Diff $file.UpdatedAt $firstUpdatedAt)秒後 項目=[$($file.Shape)]" } else { 'ファイルなし' }
        $text = "cc-ran=$attention $fileText"
        if ($text -ne $last) {
            $log.Add("$(Format-Seconds $watch.ElapsedMilliseconds) 秒：$text")
            Write-Host "    $($log[$log.Count - 1])"
            $last = $text
        }
        if ($attention -eq 'idle') { $ms = [int64]$watch.ElapsedMilliseconds; break }
        Start-Sleep -Milliseconds 500
    }
    $idleSince = (Get-LiveRows | Where-Object SessionId -eq $row.SessionId | Select-Object -First 1).Since
    $times = (@(
        "idle を見つけた時の statusUpdatedAt：working になった時刻の $(Format-Diff $firstUpdatedAt $workingSince) 秒後、見つけた時刻の $(Format-Diff $seenAt $firstUpdatedAt) 秒前"
        "cc-ran の idle の since：最初の statusUpdatedAt の $(Format-Diff $idleSince $firstUpdatedAt) 秒後"
        '変化（見つけてからの秒数）：'
    ) + @($log)) -join "`n"
    if ($null -eq $ms) {
        Add-Result 5 'Esc で中断すると idle になる' 'NG' ('セッションファイルが idle になってから 30 秒、cc-ran は ' + ((Get-LiveRows | ForEach-Object Attention) -join ',') + "`n" + $times)
    } else {
        Add-Result 5 'Esc で中断すると idle になる' 'OK' ("セッションファイルが idle になってから $(Format-Seconds $ms) 秒`n" + $times)
    }
}

function Step6 {
    Show-Step 6 '承認のダイアログを Esc で閉じる'
    if (-not (Confirm-Session 6)) { return }
    $start = Get-NowMs
    Show-Action "「$(New-FileName) というファイルを作って」と入力し、ダイアログが出たら Esc で閉じてください。"
    $ms = Wait-Until { Test-Attention @('needs_permission') $start } 180 'needs_permission になる'
    if ($null -eq $ms) { Add-Result 6 'Esc の前に needs_permission になる' '中止' '180 秒以内に needs_permission にならなかった'; return }
    Wait-Enter 'ダイアログを Esc で閉じた'
    Show-Note 'Esc で閉じた後の状態を 10 秒記録します。'
    $states = Watch-States 10
    Add-Result 6 'ダイアログを Esc で閉じたときの状態' '記録' ($states -join ' → ')
}

function Step7 {
    Show-Step 7 '/clear と /resume で行が重複しない'
    if (-not (Confirm-Session 7)) { return }
    Show-Action '/clear を実行してください。'
    Wait-Enter '/clear を実行した'
    $states = Watch-States 6
    $live = @(Get-LiveRows)
    Add-Result 7 '/clear の後に、終わっていない行が 1 つだけ' $(if ($live.Count -eq 1) { 'OK' } else { 'NG' }) ("行：" + (((Get-Rows) | ForEach-Object { "$($_.SessionId.Substring(0, 8)):$($_.Attention)" }) -join ', '))
    Show-Action '/resume を実行して、/clear の前の会話を選んでください。'
    Wait-Enter '/resume で前の会話を選んだ'
    $states = Watch-States 6
    $live = @(Get-LiveRows)
    Add-Result 7 '/resume の後に、終わっていない行が 1 つだけ' $(if ($live.Count -eq 1) { 'OK' } else { 'NG' }) ("行：" + (((Get-Rows) | ForEach-Object { "$($_.SessionId.Substring(0, 8)):$($_.Attention)" }) -join ', '))
}

function Step8 {
    Show-Step 8 '/exit の後に ended、5 分後に消える。ウィンドウを閉じても daemon が残る'
    if (-not (Confirm-Session 8)) { return }
    Show-Action '/exit を実行してください。その後、Claude Code のウィンドウを閉じてください。'
    $ms = Wait-Until { @(Get-LiveRows).Count -eq 0 -and @(Get-Rows | Where-Object Attention -eq 'ended').Count -gt 0 } 60 'ended になる'
    if ($null -eq $ms) { Add-Result 8 '/exit の後に ended' 'NG' ('60 秒以内に ended にならなかった：' + (Get-StateText)); return }
    Add-Result 8 '/exit の後に ended' 'OK' "$([math]::Round($ms / 1000, 1)) 秒"
    Wait-Enter 'Claude Code のウィンドウを閉じた'
    $alive = Get-DaemonAlive
    Add-Result 8 'ウィンドウを閉じても daemon が動いている' $(if ($alive) { 'OK' } else { 'NG' }) "v_monitor.daemon_alive = $([int]$alive)"
    Show-Note 'ended の行が消えるまで待ちます（spec は 5 分。最大 7 分待ちます）。'
    $ms = Wait-Until { @(Get-Rows).Count -eq 0 } 420 'ended の行が消える'
    Add-Result 8 'ended の行が 5 分ほどで消える' $(if ($null -ne $ms) { 'OK' } else { 'NG' }) $(if ($null -ne $ms) { "ended になってから約 $([math]::Round(($ms) / 60000, 1)) 分（ウィンドウを閉じるまでの時間を除く）" } else { '7 分たっても消えなかった' })
}

function Step9 {
    Show-Step 9 'daemon を止めても、次の Hook で起動し直す'
    if (-not (Confirm-Session 9)) { return }
    Show-Note 'cc-ran の daemon を止めます（Stop-Process -Name cc-ran）。'
    Get-Process -Name 'cc-ran' -ErrorAction SilentlyContinue | Stop-Process -Force
    $ms = Wait-Until { -not (Get-DaemonAlive) } 30 'daemon が止まったと分かる（heartbeat が 10 秒古くなる）'
    if ($null -eq $ms) { Add-Result 9 'daemon を止める' '中止' '30 秒たっても daemon_alive が 1 のまま'; return }
    Show-Action 'Claude Code のウィンドウで、何か入力してください（例「もう一度こんにちは」）。'
    $ms = Wait-Until { Get-DaemonAlive } 120 'daemon が起動し直す'
    Add-Result 9 '次の Hook で daemon が起動し直す' $(if ($null -ne $ms) { 'OK' } else { 'NG' }) $(if ($null -ne $ms) { "入力の案内から $([math]::Round($ms / 1000, 1)) 秒" } else { '120 秒以内に daemon_alive が 1 にならなかった' })
}

function Step10 {
    Show-Step 10 'セッションを 2 つ並べて、並列のサブエージェントの承認待ちが消えない'
    if (-not (Confirm-Session 10)) { return }
    # 前の手順の needs_permission が残っていると、「消えなかった」かどうかを判定できない。
    if (Test-Attention @('needs_permission')) {
        Add-Result 10 '始める前に needs_permission の行がない' '中止' ('前の手順の needs_permission が残っている：' + (Get-PairText) + "`n手順 10 は -Only 10 で単独で実行してください")
        return
    }
    Open-Session
    $ms = Wait-Until { @(Get-LiveRows).Count -ge 2 } 180 '2 つ目のセッションの行が出る（新しいウィンドウで「こんにちは」と入力）'
    Add-Result 10 'セッションを 2 つ並べると行が 2 つ' $(if ($null -ne $ms) { 'OK' } else { 'NG' }) ("行：" + ((Get-LiveRows | ForEach-Object Attention) -join ','))
    $start = Get-NowMs
    Show-Action 'どちらかのウィンドウで「サブエージェントを 2 つ並列で使い、それぞれ a.txt と b.txt を作らせて」と入力してください。ダイアログには 1 つずつ答え、1 つ目に答えたら、2 つ目には 10 秒ほど待ってから答えてください。'
    $ms = Wait-Until { Test-Attention @('needs_permission') $start } 300 'needs_permission になる'
    if ($null -eq $ms) { Add-Result 10 'サブエージェントの承認で needs_permission' '中止' '300 秒以内に needs_permission にならなかった'; return }
    Show-Note 'すべてのダイアログに答え終わったら、このウィンドウで Enter を押してください。それまでの状態を記録します。'
    # 状態は行ごとに「cc-ran の状態/セッションファイルの status（statusUpdatedAt。案内からの秒数）」。
    # DB のイベントと突き合わせられるよう、時刻も残す。
    # 判定：セッションファイルが waiting（ダイアログの表示中）の間は、cc-ran が needs_permission であること。
    $seen = [System.Collections.Generic.List[string]]::new()
    $log = [System.Collections.Generic.List[string]]::new()
    $lostPolls = 0
    # それまでに押されたキー（先に押した Enter など）を捨てる。残っていると、記録せずにすぐ終わってしまう。
    while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) }
    while ($true) {
        $pairs = @(Get-Pairs)
        $state = if ($pairs.Count -eq 0) { '(行なし)' } else { ($pairs | ForEach-Object { "$($_.Attention)/$($_.Status)($(Format-Diff $_.UpdatedAt $start))" }) -join ',' }
        if (@($pairs | Where-Object { $_.Status -eq 'waiting' -and $_.Attention -ne 'needs_permission' }).Count -gt 0) { $lostPolls++ }
        if ($seen.Count -eq 0 -or $seen[$seen.Count - 1] -ne $state) {
            $seen.Add($state)
            $log.Add((Get-Date -Format 'HH:mm:ss.f') + ' ' + $state)
            Write-Host "    $($log[$log.Count - 1])"
        }
        if ([Console]::KeyAvailable -and [Console]::ReadKey($true).Key -eq 'Enter') { break }
        Start-Sleep -Milliseconds 500
    }
    if ($seen.Count -lt 2) {
        Add-Result 10 '答え終わるまで needs_permission が残る' '中止' ("ダイアログに答える前に Enter が押された（状態の変化が記録できなかった）：`n" + ($log -join "`n"))
        return
    }
    $lostText = if ($lostPolls -gt 0) { "ダイアログの表示中に needs_permission でなかった：約 $(Format-Seconds ($lostPolls * 500)) 秒" } else { 'ダイアログの表示中は、ずっと needs_permission' }
    Add-Result 10 'ダイアログの表示中は needs_permission' $(if ($lostPolls -gt 0) { 'NG' } else { 'OK' }) ("$lostText`n状態の変化（cc-ran/セッションファイル（statusUpdatedAt：案内からの秒数））：`n" + ($log -join "`n"))
}

# ---------------------------------------------------------------------------
# 本体
# ---------------------------------------------------------------------------

if (-not (Get-Command cc-ran -ErrorAction SilentlyContinue)) {
    Write-Host 'cc-ran が PATH にありません。README の手順で置いてから、ターミナルを開き直してください。' -ForegroundColor Red
    exit 1
}

if ($Check) {
    & cc-ran doctor
    Write-Host ''
    Write-Host "DB：$DbPath（$(if (Test-Path $DbPath) { 'あり' } else { 'なし' })）"
    if (Test-Path $DbPath) {
        Write-Host "daemon_alive：$([int](Get-DaemonAlive))"
        $all = [CcRanE2eSqlite]::Query($DbPath, 'SELECT attention, display_name, cwd FROM v_sessions ORDER BY sort_rank')
        Write-Host "v_sessions：$($all.Count) 行"
        foreach ($row in $all) { Write-Host "  $($row[0])  $($row[1])  $($row[2])" }
    }
    exit 0
}

$steps = 1..10
if ($Only.Count -gt 0) {
    $steps = @($Only -split '[,\s]+' | Where-Object { $_ } | ForEach-Object { [int]$_ })
    $bad = @($steps | Where-Object { $_ -lt 1 -or $_ -gt 10 })
    if ($bad.Count -gt 0) {
        Write-Host "手順の番号は 1〜10 です：$($bad -join ', ')" -ForegroundColor Red
        exit 1
    }
}

$script:StartedAt = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
$script:TestDir = Get-NormalizedPath (Join-Path $env:TEMP ('cc-ran-e2e-' + (Get-Date -Format 'yyyyMMdd-HHmmss')))
New-Item -ItemType Directory -Force $script:TestDir | Out-Null
$script:ResultsPath = Join-Path $script:TestDir 'results.md'
Save-Results

Write-Host "テスト用のフォルダ：$($script:TestDir)"
Write-Host "結果：$($script:ResultsPath)"
Write-Host 'Claude Code のウィンドウは、このスクリプトが開きます。案内（▶）に従って操作してください。'

foreach ($number in $steps) {
    try {
        & "Step$number"
    } catch {
        Add-Result $number 'スクリプトのエラー' '中止' $_.Exception.Message
    }
}

Write-Host ''
Write-Host ('=' * 70) -ForegroundColor DarkGray
$script:Results | Format-Table Number, Result, Item, Detail -AutoSize -Wrap
Write-Host "結果を保存しました：$($script:ResultsPath)" -ForegroundColor Cyan
