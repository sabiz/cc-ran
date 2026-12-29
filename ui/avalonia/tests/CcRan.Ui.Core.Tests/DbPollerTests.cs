using Microsoft.Extensions.Time.Testing;

namespace CcRan.Ui.Core.Tests;

public sealed class DbPollerTests : IDisposable
{
    private readonly FakeTimeProvider _time = new(DateTimeOffset.FromUnixTimeMilliseconds(1_800_000_000_000));
    private readonly List<Snapshot> _updates = [];
    private readonly List<IDisposable> _cleanup = [];

    public void Dispose()
    {
        foreach (var item in Enumerable.Reverse(_cleanup))
        {
            item.Dispose();
        }
    }

    private TestDb Db(params string[] seeds)
    {
        var db = TestDb.Create(seeds);
        _cleanup.Add(db);
        return db;
    }

    private DbPoller StartPoller(string databasePath)
    {
        var poller = new DbPoller(new SessionDbReader(databasePath), _time);
        _cleanup.Add(poller);
        poller.Updated += _updates.Add;
        poller.Start();
        return poller;
    }

    private void AdvanceSeconds(double seconds) => _time.Advance(TimeSpan.FromSeconds(seconds));

    /// <summary>DB のファイルを横に退ける（接続が残っていれば Windows では失敗する）。</summary>
    private static void Hide(TestDb db)
    {
        foreach (var suffix in new[] { "-wal", "-shm" })
        {
            File.Delete(db.Path + suffix);
        }

        File.Move(db.Path, db.Path + ".hidden");
    }

    private static void Restore(TestDb db) => File.Move(db.Path + ".hidden", db.Path);

    [Fact]
    public void Start_reads_once_and_reports_it()
    {
        var db = Db("one-of-each");
        StartPoller(db.Path);

        var first = Assert.Single(_updates);
        Assert.Equal(SnapshotKind.Ok, first.Kind);
        Assert.Equal(7, first.Sessions.Count);
    }

    [Fact]
    public void No_change_no_update()
    {
        var db = Db("one-of-each");
        StartPoller(db.Path);

        AdvanceSeconds(1);
        AdvanceSeconds(1);
        AdvanceSeconds(1);

        Assert.Single(_updates);
    }

    [Fact]
    public void Change_triggers_one_update()
    {
        var db = Db("one-of-each");
        StartPoller(db.Path);

        db.Exec("UPDATE sessions SET attention = 'done' WHERE session_id = 's-working'");
        AdvanceSeconds(1);
        AdvanceSeconds(1);

        Assert.Equal(2, _updates.Count);
        Assert.Equal(Attention.Done, _updates[1].Sessions.Single(row => row.SessionId == "s-working").Attention);
    }

    [Fact]
    public void A_change_is_read_on_the_next_one_second_tick()
    {
        var db = Db("one-of-each");
        StartPoller(db.Path);
        db.Exec("UPDATE sessions SET display_name = 'renamed' WHERE session_id = 's-done'");

        _time.Advance(TimeSpan.FromMilliseconds(999));
        Assert.Single(_updates);

        _time.Advance(TimeSpan.FromMilliseconds(1));
        Assert.Equal(2, _updates.Count);
    }

    [Fact]
    public void A_change_in_the_monitor_alone_is_reported()
    {
        var db = Db("no-hooks");
        StartPoller(db.Path);

        db.Exec("UPDATE monitor_state SET hooks_seen = 1");
        AdvanceSeconds(1);

        Assert.Equal(2, _updates.Count);
        Assert.True(_updates[1].Monitor!.HooksSeen);
    }

    [Fact]
    public void Reordering_alone_is_reported()
    {
        var db = Db("one-of-each");
        StartPoller(db.Path);

        db.Exec("UPDATE sessions SET sort_rank = 100 - sort_rank");
        AdvanceSeconds(1);

        Assert.Equal(2, _updates.Count);
        Assert.Equal("s-ended", _updates[1].Sessions[0].SessionId);
    }

    [Fact]
    public void Daemon_death_is_noticed_without_writes()
    {
        var db = Db("empty");
        // daemon_alive は SQLite の実時計で決まる。期限（10 秒）の少し手前の heartbeat にして、実時間で期限を越えさせる。
        db.Exec($"UPDATE monitor_state SET daemon_heartbeat_at = {DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() - 9_000}");
        StartPoller(db.Path);
        Assert.True(Assert.Single(_updates).Monitor!.DaemonAlive);

        Thread.Sleep(1_500);
        AdvanceSeconds(1);

        Assert.Equal(2, _updates.Count);
        Assert.False(_updates[1].Monitor!.DaemonAlive);
    }

    [Fact]
    public void Database_appearing_later_is_picked_up()
    {
        var db = Db("one-of-each");
        Hide(db);
        StartPoller(db.Path);
        Assert.Equal(SnapshotKind.DatabaseMissing, Assert.Single(_updates).Kind);

        Restore(db);
        AdvanceSeconds(1);

        Assert.Equal(2, _updates.Count);
        Assert.Equal(SnapshotKind.Ok, _updates[1].Kind);
    }

    [Fact]
    public void Database_deleted_while_running_recovers()
    {
        var db = Db("one-of-each");
        StartPoller(db.Path);
        AdvanceSeconds(1);

        Hide(db);
        AdvanceSeconds(1);
        Assert.Equal(SnapshotKind.DatabaseMissing, _updates[^1].Kind);

        Restore(db);
        AdvanceSeconds(1);

        Assert.Equal([SnapshotKind.Ok, SnapshotKind.DatabaseMissing, SnapshotKind.Ok], _updates.Select(update => update.Kind));
    }

    [Fact]
    public void Corrupt_database_recovers_when_it_is_fixed()
    {
        var db = Db("one-of-each");
        StartPoller(db.Path);
        Hide(db);
        File.WriteAllText(db.Path, "not a database");
        AdvanceSeconds(1);
        Assert.Equal(SnapshotKind.Unavailable, _updates[^1].Kind);

        File.Delete(db.Path);
        Restore(db);
        AdvanceSeconds(1);

        Assert.Equal([SnapshotKind.Ok, SnapshotKind.Unavailable, SnapshotKind.Ok], _updates.Select(update => update.Kind));
    }

    [Fact]
    public void Exception_in_handler_does_not_stop_polling()
    {
        var db = Db("one-of-each");
        var poller = new DbPoller(new SessionDbReader(db.Path), _time);
        _cleanup.Add(poller);
        var calls = 0;
        poller.Updated += _ =>
        {
            calls++;
            throw new InvalidOperationException("handler failed");
        };

        poller.Start();
        db.Exec("UPDATE sessions SET display_name = 'renamed' WHERE session_id = 's-done'");
        AdvanceSeconds(1);

        Assert.Equal(2, calls);
    }

    [Fact]
    public void PollNow_reads_immediately()
    {
        var db = Db("one-of-each");
        var poller = StartPoller(db.Path);
        db.Exec("UPDATE sessions SET display_name = 'renamed' WHERE session_id = 's-done'");

        poller.PollNow();

        Assert.Equal(2, _updates.Count);
        poller.PollNow();
        Assert.Equal(2, _updates.Count);
    }

    [Fact]
    public void Dispose_stops_polling()
    {
        var db = Db("one-of-each");
        var poller = StartPoller(db.Path);

        poller.Dispose();
        db.Exec("UPDATE sessions SET display_name = 'renamed' WHERE session_id = 's-done'");
        AdvanceSeconds(5);

        Assert.Single(_updates);
        poller.Dispose();
    }
    [Fact]
    public void PollNow_after_Dispose_does_nothing()
    {
        var db = Db("one-of-each");
        var poller = StartPoller(db.Path);
        poller.Dispose();
        db.Exec("UPDATE sessions SET display_name = 'renamed' WHERE session_id = 's-done'");

        poller.PollNow();
        poller.Start();

        Assert.Single(_updates);
    }
}
