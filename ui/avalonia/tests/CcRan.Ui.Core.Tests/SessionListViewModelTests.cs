using System.ComponentModel;
using Microsoft.Extensions.Time.Testing;

namespace CcRan.Ui.Core.Tests;

public sealed class SessionListViewModelTests
{
    private const long Now = 1_800_000_100_000;

    private readonly FakeTimeProvider _time = new(DateTimeOffset.FromUnixTimeMilliseconds(Now));

    private static readonly MonitorStatus Healthy = new("1.0", DaemonAlive: true, DaemonHeartbeatAt: Now, HooksSeen: true);

    private static SessionRow Row(
        string id,
        Attention attention,
        long sortRank = 0,
        long attentionSince = Now,
        double? ratio = null,
        WindowSource source = WindowSource.Builtin,
        SessionKind kind = SessionKind.Interactive) =>
        new(id, "local", id, "/work/" + id, kind, attention, attentionSince, null, null, ratio,
            ContextLevel.Ok, source, "claude-opus-5-5", attentionSince, sortRank);

    private static Snapshot Ok(params SessionRow[] rows) => new(SnapshotKind.Ok, Healthy, rows);

    private static Snapshot OneOfEach() => Ok(
        Row("p", Attention.NeedsPermission, 0), Row("i", Attention.NeedsInput, 1), Row("e", Attention.Error, 2),
        Row("d", Attention.Done, 3), Row("w", Attention.Working, 4), Row("l", Attention.Idle, 5), Row("x", Attention.Ended, 6));

    private SessionListViewModel Vm(Snapshot snapshot)
    {
        var vm = new SessionListViewModel(_time);
        vm.Apply(snapshot);
        return vm;
    }

    private SessionItemViewModel Item(SessionRow row) => new(row, _time);

    [Fact]
    public void Sessions_keep_the_order_they_came_in()
    {
        // sort_rank と逆の順で渡しても、並べ替えない（並び順は daemon が決める）。
        var vm = Vm(Ok(Row("b", Attention.Done, 5), Row("a", Attention.Working, 1), Row("c", Attention.NeedsPermission, 9)));

        Assert.Equal(["b", "a", "c"], vm.Sessions.Select(item => item.SessionId));
    }

    [Fact]
    public void Apply_replaces_the_previous_rows()
    {
        var vm = Vm(OneOfEach());
        vm.Apply(Ok(Row("only", Attention.Working)));

        Assert.Equal(["only"], vm.Sessions.Select(item => item.SessionId));
    }

    [Fact]
    public void Badge_counts_actionable_states()
    {
        var vm = Vm(OneOfEach());

        Assert.Equal(4, vm.BadgeCount);
        Assert.Equal(Attention.NeedsPermission, vm.TopAttention);
    }

    [Fact]
    public void Badge_excludes_working_idle_ended_and_unknown()
    {
        var vm = Vm(Ok(Row("w", Attention.Working), Row("l", Attention.Idle), Row("x", Attention.Ended), Row("u", Attention.Unknown)));

        Assert.Equal(0, vm.BadgeCount);
        Assert.Null(vm.TopAttention);
    }

    [Fact]
    public void Top_attention_is_the_heaviest_counted_state_wherever_it_is()
    {
        var vm = Vm(Ok(Row("d", Attention.Done, 0), Row("w", Attention.Working, 1), Row("e", Attention.Error, 2), Row("d2", Attention.Done, 3)));

        Assert.Equal(3, vm.BadgeCount);
        Assert.Equal(Attention.Error, vm.TopAttention);
    }

    [Fact]
    public void Top_attention_for_only_done_is_done()
    {
        Assert.Equal(Attention.Done, Vm(Ok(Row("d", Attention.Done))).TopAttention);
    }

    [Fact]
    public void Top_attention_for_input_beats_error_and_done()
    {
        Assert.Equal(Attention.NeedsInput, Vm(Ok(Row("d", Attention.Done), Row("e", Attention.Error), Row("i", Attention.NeedsInput))).TopAttention);
    }

    [Theory]
    [InlineData(Attention.NeedsPermission, "承認待ち")]
    [InlineData(Attention.NeedsInput, "入力待ち")]
    [InlineData(Attention.Error, "エラー")]
    [InlineData(Attention.Done, "完了")]
    [InlineData(Attention.Working, "作業中")]
    [InlineData(Attention.Idle, "待機中")]
    [InlineData(Attention.Ended, "終了")]
    [InlineData(Attention.Unknown, "不明")]
    public void Attention_labels(Attention attention, string label)
    {
        Assert.Equal(label, Item(Row("s", attention)).AttentionLabel);
    }

    [Theory]
    [InlineData(SessionKind.Interactive, "対話")]
    [InlineData(SessionKind.Bg, "バックグラウンド")]
    [InlineData(SessionKind.Unknown, "不明")]
    public void Kind_labels(SessionKind kind, string label)
    {
        Assert.Equal(label, Item(Row("s", Attention.Working, kind: kind)).KindLabel);
    }

    [Theory]
    [InlineData(0, "0秒")]
    [InlineData(12_000, "12秒")]
    [InlineData(59_999, "59秒")]
    [InlineData(60_000, "1分")]
    [InlineData(3 * 60_000 + 59_000, "3分")]
    [InlineData(59 * 60_000 + 59_999, "59分")]
    [InlineData(3_600_000, "1時間")]
    [InlineData(90 * 60_000, "1時間")]
    [InlineData(2 * 3_600_000, "2時間")]
    [InlineData(23 * 3_600_000 + 3_599_999, "23時間")]
    [InlineData(24 * 3_600_000, "1日")]
    [InlineData(3L * 24 * 3_600_000 + 5_000, "3日")]
    public void Elapsed_text(long elapsedMs, string text)
    {
        Assert.Equal(text, Item(Row("s", Attention.Working, attentionSince: Now - elapsedMs)).ElapsedText);
    }

    [Fact]
    public void Elapsed_text_is_never_negative()
    {
        // 時計が戻って attention_since が未来になった場合（Review Focus 3）。
        Assert.Equal("0秒", Item(Row("s", Attention.Working, attentionSince: Now + 90_000)).ElapsedText);
    }

    [Theory]
    [InlineData(0.734, 73.4)]
    [InlineData(1.5, 150.0)]
    [InlineData(0.0, 0.0)]
    [InlineData(0.12345, 12.3)]
    public void Context_percent(double ratio, double percent)
    {
        Assert.Equal(percent, Item(Row("s", Attention.Working, ratio: ratio)).ContextPercent!.Value, 6);
    }

    [Fact]
    public void Context_percent_is_null_without_a_ratio()
    {
        Assert.Null(Item(Row("s", Attention.Working, ratio: null)).ContextPercent);
    }

    [Theory]
    [InlineData(WindowSource.Fallback, true)]
    [InlineData(WindowSource.Builtin, false)]
    [InlineData(WindowSource.Config, false)]
    [InlineData(WindowSource.Observed, false)]
    [InlineData(WindowSource.Unknown, false)]
    public void Estimated_only_for_fallback(WindowSource source, bool estimated)
    {
        Assert.Equal(estimated, Item(Row("s", Attention.Working, source: source)).IsEstimated);
    }

    [Fact]
    public void Database_missing_shows_monitor_stopped_and_plugin_missing()
    {
        var vm = Vm(new Snapshot(SnapshotKind.DatabaseMissing, null, []));

        Assert.Equal([BannerKind.MonitorStopped, BannerKind.PluginMissing], vm.Banners);
        Assert.Empty(vm.Sessions);
        Assert.False(vm.IsEmpty);
    }

    [Fact]
    public void Daemon_dead_shows_monitor_stopped()
    {
        var vm = Vm(new Snapshot(SnapshotKind.Ok, Healthy with { DaemonAlive = false }, [Row("w", Attention.Working)]));

        Assert.Equal([BannerKind.MonitorStopped], vm.Banners);
        Assert.Single(vm.Sessions);
    }

    [Fact]
    public void Hooks_not_seen_shows_plugin_missing()
    {
        var vm = Vm(new Snapshot(SnapshotKind.Ok, Healthy with { HooksSeen = false }, []));

        Assert.Equal([BannerKind.PluginMissing], vm.Banners);
    }

    [Fact]
    public void Hooks_seen_hides_plugin_missing()
    {
        Assert.DoesNotContain(BannerKind.PluginMissing, Vm(Ok()).Banners);
    }

    [Fact]
    public void Stopped_daemon_and_no_hooks_show_both_banners()
    {
        var vm = Vm(new Snapshot(SnapshotKind.Ok, new MonitorStatus("1.0", false, null, false), []));

        Assert.Equal([BannerKind.MonitorStopped, BannerKind.PluginMissing], vm.Banners);
    }

    [Fact]
    public void Contract_mismatch_shows_only_that_banner_and_no_rows()
    {
        var vm = Vm(OneOfEach());
        // 行が付いてきても出さない（読み取りの側で落とすが、ここでも守る）。
        vm.Apply(new Snapshot(SnapshotKind.ContractMismatch, new MonitorStatus("2.0", false, null, false), [Row("v2", Attention.Done)]));

        Assert.Equal([BannerKind.ContractMismatch], vm.Banners);
        Assert.Empty(vm.Sessions);
        Assert.Equal(0, vm.BadgeCount);
        Assert.Null(vm.TopAttention);
        Assert.False(vm.IsEmpty);
    }

    [Fact]
    public void Healthy_shows_no_banner()
    {
        Assert.Empty(Vm(OneOfEach()).Banners);
    }

    [Fact]
    public void Empty_state_only_when_ok_and_no_rows()
    {
        Assert.True(Vm(Ok()).IsEmpty);
        Assert.False(Vm(OneOfEach()).IsEmpty);
        Assert.False(Vm(new Snapshot(SnapshotKind.Unavailable, null, [])).IsEmpty);
    }

    [Fact]
    public void Unavailable_keeps_the_previous_rows_and_shows_an_error()
    {
        var vm = Vm(OneOfEach());
        vm.Apply(new Snapshot(SnapshotKind.Unavailable, null, []));

        Assert.Equal(7, vm.Sessions.Count);
        Assert.Equal(4, vm.BadgeCount);
        Assert.Empty(vm.Banners);
        Assert.Equal(SessionListViewModel.ReadErrorMessage, vm.LastError);

        vm.Apply(OneOfEach());
        Assert.Null(vm.LastError);
    }

    [Fact]
    public void Unavailable_at_start_shows_the_error_and_no_rows()
    {
        var vm = Vm(new Snapshot(SnapshotKind.Unavailable, null, []));

        Assert.Empty(vm.Sessions);
        Assert.Equal(SessionListViewModel.ReadErrorMessage, vm.LastError);
    }

    [Fact]
    public void No_error_when_healthy()
    {
        Assert.Null(Vm(OneOfEach()).LastError);
    }

    [Fact]
    public void Apply_notifies_property_changes()
    {
        var vm = Vm(new Snapshot(SnapshotKind.Ok, Healthy with { DaemonAlive = false }, []));
        var changed = new List<string?>();
        ((INotifyPropertyChanged)vm).PropertyChanged += (_, e) => changed.Add(e.PropertyName);

        vm.Apply(OneOfEach());

        Assert.Contains(nameof(SessionListViewModel.BadgeCount), changed);
        Assert.Contains(nameof(SessionListViewModel.TopAttention), changed);
        Assert.Contains(nameof(SessionListViewModel.IsEmpty), changed);
        Assert.Contains(nameof(SessionListViewModel.Banners), changed);
    }

    [Fact]
    public void Apply_notifies_errors_and_banners()
    {
        var vm = Vm(OneOfEach());
        var changed = new List<string?>();
        ((INotifyPropertyChanged)vm).PropertyChanged += (_, e) => changed.Add(e.PropertyName);

        vm.Apply(new Snapshot(SnapshotKind.DatabaseMissing, null, []));
        vm.Apply(new Snapshot(SnapshotKind.Unavailable, null, []));

        Assert.Contains(nameof(SessionListViewModel.Banners), changed);
        Assert.Contains(nameof(SessionListViewModel.LastError), changed);
    }

    [Fact]
    public void Tick_refreshes_elapsed_text()
    {
        var vm = Vm(Ok(Row("w", Attention.Working, attentionSince: Now - 10_000)));
        var item = vm.Sessions[0];
        var changed = new List<string?>();
        item.PropertyChanged += (_, e) => changed.Add(e.PropertyName);
        Assert.Equal("10秒", item.ElapsedText);

        _time.Advance(TimeSpan.FromSeconds(50));
        Assert.Equal("10秒", item.ElapsedText);
        vm.Tick();

        Assert.Equal("1分", item.ElapsedText);
        Assert.Contains(nameof(SessionItemViewModel.ElapsedText), changed);
    }

    [Fact]
    public void Tick_without_a_visible_change_does_not_notify()
    {
        var vm = Vm(Ok(Row("w", Attention.Working, attentionSince: Now - 2 * 3_600_000)));
        var item = vm.Sessions[0];
        var changed = new List<string?>();
        item.PropertyChanged += (_, e) => changed.Add(e.PropertyName);

        _time.Advance(TimeSpan.FromSeconds(1));
        vm.Tick();

        Assert.Empty(changed);
    }

    [Fact]
    public void Item_shows_the_row_values()
    {
        var row = Row("s", Attention.Working) with { Cwd = null, Model = null };
        var item = Item(row);

        Assert.Equal("s", item.DisplayName);
        Assert.Null(item.Cwd);
        Assert.Null(item.Model);
        Assert.Equal(ContextLevel.Ok, item.ContextLevel);
        Assert.Equal(Attention.Working, item.Attention);
    }
}

/// <summary>読み取りのたびに行を作り直さず、同じセッションの行は同じ ViewModel のまま中身を変える（右クリックのメニューやマウスの位置が消えないように）。</summary>
public sealed class SessionListReconcileTests
{
    private const long Now = 1_800_000_100_000;

    private readonly FakeTimeProvider _time = new(DateTimeOffset.FromUnixTimeMilliseconds(Now));

    private static SessionRow Row(string id, Attention attention = Attention.Working, long attentionSince = Now) =>
        new(id, "local", id, "/work/" + id, SessionKind.Interactive, attention, attentionSince, null, null, null,
            ContextLevel.Ok, WindowSource.Builtin, "claude-opus-5-5", attentionSince, 0);

    private static Snapshot Ok(long heartbeat, params SessionRow[] rows) =>
        new(SnapshotKind.Ok, new MonitorStatus("1.0", true, heartbeat, true), rows);

    [Fact]
    public void Same_sessions_keep_their_items()
    {
        var vm = new SessionListViewModel(_time);
        vm.Apply(Ok(Now, Row("a"), Row("b")));
        var before = vm.Sessions.ToList();

        vm.Apply(Ok(Now + 2_000, Row("a"), Row("b")));

        Assert.Same(before[0], vm.Sessions[0]);
        Assert.Same(before[1], vm.Sessions[1]);
    }

    [Fact]
    public void A_changed_row_updates_its_item_and_notifies()
    {
        var vm = new SessionListViewModel(_time);
        vm.Apply(Ok(Now, Row("a", Attention.Working, Now - 60_000)));
        var item = vm.Sessions[0];
        var changed = new List<string?>();
        item.PropertyChanged += (_, e) => changed.Add(e.PropertyName);

        vm.Apply(Ok(Now, Row("a", Attention.NeedsInput, Now - 5_000)));

        Assert.Same(item, vm.Sessions[0]);
        Assert.Equal(Attention.NeedsInput, item.Attention);
        Assert.Equal("入力待ち", item.AttentionLabel);
        Assert.Equal("5秒", item.ElapsedText);
        Assert.NotEmpty(changed);
    }

    [Fact]
    public void A_row_that_gains_a_cwd_tells_its_commands()
    {
        var vm = new SessionListViewModel(_time, actions: new RecordingActions());
        vm.Apply(Ok(Now, Row("a") with { Cwd = null }));
        var item = vm.Sessions[0];
        Assert.False(item.OpenFolderCommand.CanExecute(null));
        var raised = new List<string>();
        item.OpenFolderCommand.CanExecuteChanged += (_, _) => raised.Add("open");
        item.CopyPathCommand.CanExecuteChanged += (_, _) => raised.Add("copy");

        vm.Apply(Ok(Now, Row("a")));

        Assert.Equal(["open", "copy"], raised);
        Assert.True(item.OpenFolderCommand.CanExecute(null));
        Assert.True(item.CopyPathCommand.CanExecute(null));
    }

    [Fact]
    public void An_unchanged_row_does_not_notify()
    {
        var vm = new SessionListViewModel(_time);
        vm.Apply(Ok(Now, Row("a")));
        var changed = new List<string?>();
        vm.Sessions[0].PropertyChanged += (_, e) => changed.Add(e.PropertyName);

        vm.Apply(Ok(Now + 2_000, Row("a")));

        Assert.Empty(changed);
    }

    [Fact]
    public void Rows_follow_order_additions_and_removals()
    {
        var vm = new SessionListViewModel(_time);
        vm.Apply(Ok(Now, Row("a"), Row("b"), Row("c")));
        var a = vm.Sessions[0];

        vm.Apply(Ok(Now, Row("c"), Row("a"), Row("d")));

        Assert.Equal(["c", "a", "d"], vm.Sessions.Select(item => item.SessionId));
        Assert.Same(a, vm.Sessions[1]);

        vm.Apply(Ok(Now));
        Assert.Empty(vm.Sessions);
    }
}
