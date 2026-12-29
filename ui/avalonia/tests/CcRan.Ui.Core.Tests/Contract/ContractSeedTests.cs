namespace CcRan.Ui.Core.Tests.Contract;

/// <summary><c>contracts/fixtures/db-seeds</c> が契約どおりの状態を作ること。</summary>
public sealed class ContractSeedTests
{
    public static TheoryData<string> AllSeeds => new(
        "one-of-each", "context-levels", "empty", "no-hooks", "daemon-dead", "contract-2", "japanese-long");

    [Theory]
    [MemberData(nameof(AllSeeds))]
    public void Every_seed_applies_after_init(string seed)
    {
        Assert.True(File.Exists(TestDb.SeedPath(seed)), $"{seed}.sql がない");
        using var db = TestDb.Create(seed);
        Assert.Equal(1L, db.Scalar("SELECT COUNT(*) FROM v_monitor"));
    }

    [Fact]
    public void One_of_each_has_the_seven_attention_values_in_severity_order()
    {
        using var db = TestDb.Create("one-of-each");
        Assert.Equal(
            ["needs_permission", "needs_input", "error", "done", "working", "idle", "ended"],
            db.Column("SELECT attention FROM v_sessions ORDER BY sort_rank"));
    }

    [Fact]
    public void Contract_2_reports_version_2_0()
    {
        using var db = TestDb.Create("contract-2");
        Assert.Equal("2.0", db.Scalar("SELECT contract_version FROM v_monitor"));
    }

    [Fact]
    public void Empty_has_no_sessions_and_has_seen_hooks()
    {
        using var db = TestDb.Create("empty");
        Assert.Equal(0L, db.Scalar("SELECT COUNT(*) FROM v_sessions"));
        Assert.Equal(1L, db.Scalar("SELECT hooks_seen FROM v_monitor"));
        Assert.NotNull(db.Scalar("SELECT daemon_heartbeat_at FROM v_monitor"));
    }

    [Fact]
    public void No_hooks_has_not_seen_hooks_and_no_heartbeat()
    {
        using var db = TestDb.Create("no-hooks");
        Assert.Equal(0L, db.Scalar("SELECT hooks_seen FROM v_monitor"));
        Assert.Equal(DBNull.Value, db.Scalar("SELECT daemon_heartbeat_at FROM v_monitor"));
    }

    [Fact]
    public void Daemon_dead_has_a_stale_heartbeat()
    {
        using var db = TestDb.Create("daemon-dead");
        Assert.NotNull(db.Scalar("SELECT daemon_heartbeat_at FROM v_monitor"));
        Assert.Equal(0L, db.Scalar("SELECT daemon_alive FROM v_monitor"));
    }

    [Fact]
    public void Fresh_heartbeat_makes_the_daemon_alive()
    {
        using var db = TestDb.Create("empty").WithFreshHeartbeat();
        Assert.Equal(1L, db.Scalar("SELECT daemon_alive FROM v_monitor"));
    }

    [Fact]
    public void Context_levels_cover_every_level_fallback_and_a_ratio_over_one()
    {
        using var db = TestDb.Create("context-levels");
        Assert.Equal(["critical", "ok", "unknown", "warn"], db.Column("SELECT DISTINCT context_level FROM v_sessions ORDER BY 1"));
        Assert.Equal(1L, db.Scalar("SELECT COUNT(*) FROM v_sessions WHERE window_source = 'fallback'"));
        Assert.Equal(1L, db.Scalar("SELECT COUNT(*) FROM v_sessions WHERE context_ratio > 1.0"));
        Assert.Equal(1L, db.Scalar("SELECT COUNT(*) FROM v_sessions WHERE context_ratio IS NULL"));
    }

    [Fact]
    public void Japanese_long_has_non_ascii_names_and_a_long_cwd()
    {
        using var db = TestDb.Create("japanese-long");
        Assert.Contains(db.Column("SELECT display_name FROM v_sessions"), name => name.Any(c => c > 0x7F));
        Assert.True((long)db.Scalar("SELECT MAX(length(cwd)) FROM v_sessions")! >= 200);
    }
}
