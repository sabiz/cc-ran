namespace CcRan.Ui.Core.Tests;

public sealed class SessionDbReaderTests
{
    private static Snapshot ReadFrom(TestDb db) => new SessionDbReader(db.Path).Read();

    private static SessionRow Row(Snapshot snapshot, string sessionId) =>
        Assert.Single(snapshot.Sessions, row => row.SessionId == sessionId);

    [Fact]
    public void Read_returns_rows_in_sort_rank_order()
    {
        using var db = TestDb.Create("one-of-each");
        // 挿入の順（rowid）と逆にして、ORDER BY sort_rank がないと通らないようにする。
        db.Exec("UPDATE sessions SET sort_rank = 100 - sort_rank");

        var snapshot = ReadFrom(db);

        Assert.Equal(SnapshotKind.Ok, snapshot.Kind);
        Assert.Equal(
            ["s-ended", "s-idle", "s-working", "s-done", "s-error", "s-input", "s-permission"],
            snapshot.Sessions.Select(row => row.SessionId));
    }

    [Fact]
    public void Read_maps_every_column()
    {
        using var db = TestDb.Create("context-levels");
        var snapshot = ReadFrom(db);

        Assert.Equal(
            new SessionRow("c-warn", "local", "warn", "/work/warn", SessionKind.Interactive, Attention.Working,
                1800000000000, 146800, 200000, 0.734, ContextLevel.Warn, WindowSource.Config, "claude-opus-5-5",
                1800000000000, 1),
            Row(snapshot, "c-warn"));
        Assert.Equal(ContextLevel.Ok, Row(snapshot, "c-ok").ContextLevel);
        Assert.Equal(WindowSource.Builtin, Row(snapshot, "c-ok").WindowSource);
        Assert.Equal(ContextLevel.Critical, Row(snapshot, "c-critical").ContextLevel);
        Assert.Equal(WindowSource.Observed, Row(snapshot, "c-critical").WindowSource);
        Assert.Equal(WindowSource.Fallback, Row(snapshot, "c-fallback").WindowSource);

        var unknown = Row(snapshot, "c-unknown");
        Assert.Null(unknown.ContextUsedTokens);
        Assert.Null(unknown.ContextRatio);
        Assert.Null(unknown.Model);
        Assert.Equal(ContextLevel.Unknown, unknown.ContextLevel);
        Assert.Equal(WindowSource.Unknown, unknown.WindowSource);

        // 1.0 を超える使用率は、そのまま返す。
        Assert.Equal(1.5, Row(snapshot, "c-over").ContextRatio);
    }

    [Fact]
    public void Read_maps_every_attention_and_kind()
    {
        using var db = TestDb.Create("one-of-each");
        var snapshot = ReadFrom(db);

        Assert.Equal(
            [Attention.NeedsPermission, Attention.NeedsInput, Attention.Error, Attention.Done, Attention.Working, Attention.Idle, Attention.Ended],
            snapshot.Sessions.Select(row => row.Attention));
        Assert.Equal(SessionKind.Bg, Row(snapshot, "s-error").Kind);
        Assert.Equal(SessionKind.Unknown, Row(snapshot, "s-idle").Kind);
        Assert.Null(Row(snapshot, "s-ended").Cwd);
        Assert.Null(Row(snapshot, "s-idle").ContextWindowTokens);
    }

    [Fact]
    public void Missing_database_returns_DatabaseMissing_and_does_not_create_it()
    {
        using var db = TestDb.Create();
        var directory = Path.Combine(db.Directory, "not-yet");
        var path = Path.Combine(directory, "cc-ran.db");

        var snapshot = new SessionDbReader(path).Read();

        Assert.Equal(SnapshotKind.DatabaseMissing, snapshot.Kind);
        Assert.Null(snapshot.Monitor);
        Assert.Empty(snapshot.Sessions);
        Assert.False(Directory.Exists(directory));
    }

    [Fact]
    public void Missing_file_in_an_existing_directory_creates_nothing()
    {
        using var db = TestDb.Create();
        var path = Path.Combine(db.Directory, "other.db");

        Assert.Equal(SnapshotKind.DatabaseMissing, new SessionDbReader(path).Read().Kind);
        Assert.False(File.Exists(path));
        Assert.False(File.Exists(path + "-wal"));
        Assert.False(File.Exists(path + "-shm"));
    }

    [Fact]
    public void Contract_major_mismatch_returns_no_rows()
    {
        using var db = TestDb.Create("contract-2");
        var snapshot = ReadFrom(db);

        Assert.Equal(SnapshotKind.ContractMismatch, snapshot.Kind);
        Assert.Empty(snapshot.Sessions);
        Assert.NotNull(snapshot.Monitor);
        Assert.Equal("2.0", snapshot.Monitor.ContractVersion);
    }

    [Theory]
    [InlineData("1.7")]
    [InlineData("1.0")]
    public void Contract_minor_difference_is_ok(string version)
    {
        using var db = TestDb.Create("one-of-each");
        db.Exec($"UPDATE monitor_state SET contract_version = '{version}'");
        var snapshot = ReadFrom(db);

        Assert.Equal(SnapshotKind.Ok, snapshot.Kind);
        Assert.Equal(7, snapshot.Sessions.Count);
        Assert.Equal(version, snapshot.Monitor!.ContractVersion);
    }

    [Theory]
    [InlineData("10.0")]
    [InlineData("0.9")]
    [InlineData("garbage")]
    public void Other_majors_and_unreadable_versions_are_a_mismatch(string version)
    {
        using var db = TestDb.Create("one-of-each");
        db.Exec($"UPDATE monitor_state SET contract_version = '{version}'");
        var snapshot = ReadFrom(db);

        Assert.Equal(SnapshotKind.ContractMismatch, snapshot.Kind);
        Assert.Empty(snapshot.Sessions);
    }

    [Fact]
    public void Monitor_flags_are_mapped()
    {
        using (var noHooks = TestDb.Create("no-hooks"))
        {
            Assert.Equal(new MonitorStatus("1.0", false, null, false), ReadFrom(noHooks).Monitor);
        }

        using (var dead = TestDb.Create("daemon-dead"))
        {
            Assert.Equal(new MonitorStatus("1.0", false, 1000, true), ReadFrom(dead).Monitor);
        }

        using var alive = TestDb.Create("empty").WithFreshHeartbeat();
        var monitor = ReadFrom(alive).Monitor!;
        Assert.True(monitor.DaemonAlive);
        Assert.True(monitor.HooksSeen);
        Assert.NotNull(monitor.DaemonHeartbeatAt);
    }

    [Fact]
    public void Empty_database_is_ok_with_no_rows()
    {
        using var db = TestDb.Create("empty");
        var snapshot = ReadFrom(db);

        Assert.Equal(SnapshotKind.Ok, snapshot.Kind);
        Assert.Empty(snapshot.Sessions);
    }

    [Fact]
    public void Unknown_enum_values_do_not_throw()
    {
        using var db = TestDb.Create();
        // v_sessions と同じ列を持つ VIEW に差し替えて、契約にない値を返させる。
        db.Exec("""
            DROP VIEW v_sessions;
            CREATE VIEW v_sessions AS SELECT
                's-new' AS session_id, 'local' AS origin, 'new' AS display_name, NULL AS cwd, 'robot' AS kind,
                'needs_coffee' AS attention, 1 AS attention_since, NULL AS context_used_tokens,
                NULL AS context_window_tokens, NULL AS context_ratio, 'mega' AS context_level,
                'psychic' AS window_source, NULL AS model, 1 AS last_activity_at, 0 AS sort_rank;
            """);

        var snapshot = ReadFrom(db);

        Assert.Equal(SnapshotKind.Ok, snapshot.Kind);
        var row = Assert.Single(snapshot.Sessions);
        Assert.Equal(Attention.Unknown, row.Attention);
        Assert.Equal(SessionKind.Unknown, row.Kind);
        Assert.Equal(ContextLevel.Unknown, row.ContextLevel);
        Assert.Equal(WindowSource.Unknown, row.WindowSource);
    }

    [Fact]
    public void Extra_columns_at_the_end_are_ignored()
    {
        using var db = TestDb.Create("one-of-each");
        // minor で末尾に列が増えた VIEW（契約のバージョンの規則）。
        db.Exec("""
            DROP VIEW v_sessions;
            CREATE VIEW v_sessions AS SELECT 'x' AS added_first, session_id, origin, display_name, cwd, kind, attention,
                attention_since, context_used_tokens, context_window_tokens, NULL AS context_ratio, context_level,
                window_source, model, last_activity_at, sort_rank, 'later' AS added_later FROM sessions;
            """);

        var snapshot = ReadFrom(db);

        Assert.Equal(SnapshotKind.Ok, snapshot.Kind);
        Assert.Equal("permission", snapshot.Sessions[0].DisplayName);
    }

    [Fact]
    public void Corrupt_file_returns_Unavailable()
    {
        using var db = TestDb.Create();
        var path = Path.Combine(db.Directory, "broken.db");
        File.WriteAllText(path, "this is not a database, just some bytes that do not start with the SQLite header.\n");

        var snapshot = new SessionDbReader(path).Read();

        Assert.Equal(SnapshotKind.Unavailable, snapshot.Kind);
        Assert.Null(snapshot.Monitor);
        Assert.Empty(snapshot.Sessions);
    }

    [Fact]
    public void Database_without_the_views_returns_Unavailable()
    {
        using var db = TestDb.Create();
        db.Exec("DROP VIEW v_monitor");

        Assert.Equal(SnapshotKind.Unavailable, ReadFrom(db).Kind);
    }

    [Fact]
    public void Reader_cannot_write()
    {
        using var db = TestDb.Create("one-of-each");
        var before = File.ReadAllBytes(db.Path);

        ReadFrom(db);
        ReadFrom(db);

        Assert.Equal(before, File.ReadAllBytes(db.Path));
    }

    [Fact]
    public void Reads_while_a_writer_holds_a_transaction()
    {
        using var db = TestDb.Create("one-of-each");
        using var writer = db.OpenWriter();
        using (var command = writer.CreateCommand())
        {
            command.CommandText = "BEGIN IMMEDIATE; UPDATE sessions SET display_name = 'changed' WHERE session_id = 's-permission'";
            command.ExecuteNonQuery();
        }

        var snapshot = ReadFrom(db);

        Assert.Equal(SnapshotKind.Ok, snapshot.Kind);
        Assert.Equal("permission", Row(snapshot, "s-permission").DisplayName);
    }

    [Fact]
    public void Each_read_sees_the_latest_commit()
    {
        using var db = TestDb.Create("one-of-each");
        var reader = new SessionDbReader(db.Path);
        Assert.Equal("permission", Row(reader.Read(), "s-permission").DisplayName);

        db.Exec("UPDATE sessions SET display_name = 'changed' WHERE session_id = 's-permission'");

        Assert.Equal("changed", Row(reader.Read(), "s-permission").DisplayName);
    }

    [Fact]
    public void Read_leaves_no_connection_open()
    {
        using var db = TestDb.Create("one-of-each");
        var reader = new SessionDbReader(db.Path);
        reader.Read();

        // 接続やプールが残っていると、Windows では消せない（spec §5.2）。
        foreach (var suffix in new[] { "", "-wal", "-shm" })
        {
            if (File.Exists(db.Path + suffix))
            {
                File.Delete(db.Path + suffix);
            }
        }

        Assert.Equal(SnapshotKind.DatabaseMissing, reader.Read().Kind);
    }

    [Fact]
    public void Works_with_non_ascii_path()
    {
        using var db = TestDb.CreateIn("日本語 のフォルダ", "one-of-each");
        var snapshot = ReadFrom(db);

        Assert.Equal(SnapshotKind.Ok, snapshot.Kind);
        Assert.Equal(7, snapshot.Sessions.Count);
    }

    [Fact]
    public void Japanese_text_round_trips()
    {
        using var db = TestDb.Create("japanese-long");
        var row = Row(ReadFrom(db), "j-1");

        Assert.StartsWith("日本語のセッション名", row.DisplayName);
        Assert.StartsWith(@"C:\Users\テストユーザー\", row.Cwd);
    }
}

public sealed class DataDirectoryTests
{
    private static Func<string, string?> Env(params (string Key, string Value)[] values) =>
        key => values.FirstOrDefault(pair => pair.Key == key).Value;

    [Fact]
    public void CC_RAN_HOME_wins_on_both_systems()
    {
        var env = Env(("CC_RAN_HOME", @"D:\custom"), ("LOCALAPPDATA", @"C:\Users\demo\AppData\Local"));
        Assert.Equal(@"D:\custom", DataDirectory.Resolve(env, isWindows: true, @"C:\Users\demo"));
        Assert.Equal(@"D:\custom", DataDirectory.Resolve(env, isWindows: false, "/Users/demo"));
    }

    [Fact]
    public void Empty_CC_RAN_HOME_is_ignored()
    {
        var env = Env(("CC_RAN_HOME", ""), ("LOCALAPPDATA", @"C:\Users\demo\AppData\Local"));
        Assert.Equal(@"C:\Users\demo\AppData\Local\cc-ran", DataDirectory.Resolve(env, isWindows: true, @"C:\Users\demo"));
    }

    [Fact]
    public void Windows_uses_LOCALAPPDATA()
    {
        var env = Env(("LOCALAPPDATA", @"C:\Users\demo\AppData\Local"));
        Assert.Equal(@"C:\Users\demo\AppData\Local\cc-ran", DataDirectory.Resolve(env, isWindows: true, @"C:\Users\demo"));
    }

    [Fact]
    public void Windows_without_LOCALAPPDATA_uses_the_home_directory()
    {
        Assert.Equal(@"C:\Users\demo\AppData\Local\cc-ran", DataDirectory.Resolve(Env(), isWindows: true, @"C:\Users\demo"));
        Assert.Equal(@"C:\Users\demo\AppData\Local\cc-ran", DataDirectory.Resolve(Env(("LOCALAPPDATA", "")), isWindows: true, @"C:\Users\demo"));
    }

    [Fact]
    public void MacOS_uses_application_support_with_slashes()
    {
        var env = Env(("LOCALAPPDATA", @"C:\should\not\be\used"));
        Assert.Equal("/Users/demo/Library/Application Support/cc-ran", DataDirectory.Resolve(env, isWindows: false, "/Users/demo"));
    }

    [Fact]
    public void DatabasePath_is_cc_ran_db_in_the_directory()
    {
        var dataDir = Path.Combine(Path.GetTempPath(), "cc-ran");
        Assert.Equal(Path.Combine(dataDir, "cc-ran.db"), DataDirectory.DatabasePath(dataDir));
    }
}
