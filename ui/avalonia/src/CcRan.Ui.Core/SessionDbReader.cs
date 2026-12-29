using Microsoft.Data.Sqlite;

namespace CcRan.Ui.Core;

/// <summary>
/// <c>v_sessions</c> と <c>v_monitor</c> を読む（契約 1.0）。
/// <list type="bullet">
/// <item>読むたびに <c>Mode=ReadOnly;Pooling=False</c> で接続を開き、読み終えたら閉じる。接続を開いたままにしない。</item>
/// <item>DB を作らない、書かない。ファイルがなければ <see cref="SnapshotKind.DatabaseMissing"/>（<c>-wal</c> と <c>-shm</c> も作らない）。</item>
/// <item>列は名前で指定して読む（<c>SELECT *</c> は使わない）。行は <c>sort_rank</c> の順。</item>
/// <item><c>contract_version</c> の major が 1 でなければ <see cref="SnapshotKind.ContractMismatch"/>。行は読まず、<c>Monitor</c> だけ返す。</item>
/// <item>知らない列挙値は <c>Unknown</c> にする。読めないとき（壊れている、ロックなど）は <see cref="SnapshotKind.Unavailable"/>。例外は外に出さない。</item>
/// </list>
/// </summary>
public sealed class SessionDbReader(string databasePath)
{
    /// <summary>この UI が知っている契約の major。</summary>
    public const int SupportedContractMajor = 1;

    private const string MonitorSql =
        "SELECT contract_version, daemon_alive, daemon_heartbeat_at, hooks_seen FROM v_monitor";

    private const string SessionsSql =
        "SELECT session_id, origin, display_name, cwd, kind, attention, attention_since, context_used_tokens, " +
        "context_window_tokens, context_ratio, context_level, window_source, model, last_activity_at, sort_rank " +
        "FROM v_sessions ORDER BY sort_rank";

    private static readonly Snapshot Missing = new(SnapshotKind.DatabaseMissing, null, []);
    private static readonly Snapshot Unavailable = new(SnapshotKind.Unavailable, null, []);

    /// <summary>読む DB のファイルのパス。</summary>
    public string DatabasePath { get; } = databasePath;

    /// <summary>今の状態を 1 回読む。</summary>
    public Snapshot Read()
    {
        // 読み取り専用でも、ないファイルを開こうとすると失敗する。先に確かめて「ない」と「読めない」を分ける。
        if (!File.Exists(DatabasePath))
        {
            return Missing;
        }

        try
        {
            using var connection = new SqliteConnection(new SqliteConnectionStringBuilder
            {
                DataSource = DatabasePath,
                Mode = SqliteOpenMode.ReadOnly,
                Pooling = false,
            }.ToString());
            connection.Open();
            // 2 つの VIEW を同じ時点で読む（短い読み取りのトランザクション）。
            using var transaction = connection.BeginTransaction(deferred: true);

            var monitor = ReadMonitor(connection, transaction);
            if (monitor is null)
            {
                return Unavailable;
            }

            if (!IsSupported(monitor.ContractVersion))
            {
                return new Snapshot(SnapshotKind.ContractMismatch, monitor, []);
            }

            return new Snapshot(SnapshotKind.Ok, monitor, ReadSessions(connection, transaction));
        }
        catch (Exception)
        {
            // 読んでいる間に消された場合は「ない」、それ以外は「読めない」。次のポーリングでまた試す。
            return File.Exists(DatabasePath) ? Unavailable : Missing;
        }
    }

    private static MonitorStatus? ReadMonitor(SqliteConnection connection, SqliteTransaction transaction)
    {
        using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = MonitorSql;
        using var reader = command.ExecuteReader();
        if (!reader.Read())
        {
            return null;
        }

        return new MonitorStatus(
            ContractVersion: reader.GetString(0),
            DaemonAlive: reader.GetInt64(1) == 1,
            DaemonHeartbeatAt: reader.IsDBNull(2) ? null : reader.GetInt64(2),
            HooksSeen: reader.GetInt64(3) == 1);
    }

    private static List<SessionRow> ReadSessions(SqliteConnection connection, SqliteTransaction transaction)
    {
        using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = SessionsSql;
        using var reader = command.ExecuteReader();
        var rows = new List<SessionRow>();
        while (reader.Read())
        {
            rows.Add(new SessionRow(
                SessionId: reader.GetString(0),
                Origin: reader.GetString(1),
                DisplayName: reader.GetString(2),
                Cwd: reader.IsDBNull(3) ? null : reader.GetString(3),
                Kind: ParseKind(reader.GetString(4)),
                Attention: ParseAttention(reader.GetString(5)),
                AttentionSince: reader.GetInt64(6),
                ContextUsedTokens: reader.IsDBNull(7) ? null : reader.GetInt64(7),
                ContextWindowTokens: reader.IsDBNull(8) ? null : reader.GetInt64(8),
                ContextRatio: reader.IsDBNull(9) ? null : reader.GetDouble(9),
                ContextLevel: ParseContextLevel(reader.GetString(10)),
                WindowSource: ParseWindowSource(reader.GetString(11)),
                Model: reader.IsDBNull(12) ? null : reader.GetString(12),
                LastActivityAt: reader.GetInt64(13),
                SortRank: reader.GetInt64(14)));
        }

        return rows;
    }

    /// <summary><c>major.minor</c> の major が <see cref="SupportedContractMajor"/> か。読めない値は不一致。</summary>
    private static bool IsSupported(string contractVersion)
    {
        var major = contractVersion.Split('.')[0];
        return int.TryParse(major, System.Globalization.NumberStyles.None, System.Globalization.CultureInfo.InvariantCulture, out var value)
            && value == SupportedContractMajor;
    }

    private static Attention ParseAttention(string value) => value switch
    {
        "needs_permission" => Attention.NeedsPermission,
        "needs_input" => Attention.NeedsInput,
        "error" => Attention.Error,
        "done" => Attention.Done,
        "working" => Attention.Working,
        "idle" => Attention.Idle,
        "ended" => Attention.Ended,
        _ => Attention.Unknown,
    };

    private static SessionKind ParseKind(string value) => value switch
    {
        "interactive" => SessionKind.Interactive,
        "bg" => SessionKind.Bg,
        _ => SessionKind.Unknown,
    };

    private static ContextLevel ParseContextLevel(string value) => value switch
    {
        "ok" => ContextLevel.Ok,
        "warn" => ContextLevel.Warn,
        "critical" => ContextLevel.Critical,
        _ => ContextLevel.Unknown,
    };

    private static WindowSource ParseWindowSource(string value) => value switch
    {
        "config" => WindowSource.Config,
        "builtin" => WindowSource.Builtin,
        "observed" => WindowSource.Observed,
        "fallback" => WindowSource.Fallback,
        _ => WindowSource.Unknown,
    };
}
