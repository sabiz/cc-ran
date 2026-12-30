using System.ComponentModel;
using Microsoft.Extensions.Time.Testing;

namespace CcRan.Ui.Core.Tests;

/// <summary>View（Task 6）が使う、表示用の値。</summary>
public sealed class ViewFacingPropertiesTests
{
    private readonly FakeTimeProvider _time = new(DateTimeOffset.FromUnixTimeMilliseconds(1_800_000_000_000));

    private static SessionRow Row(Attention attention = Attention.Working, double? ratio = null, ContextLevel level = ContextLevel.Ok) =>
        new("s", "local", "s", "/work/s", SessionKind.Interactive, attention, 1_800_000_000_000, null, null, ratio,
            level, WindowSource.Builtin, null, 1_800_000_000_000, 0);

    private SessionItemViewModel Item(SessionRow row) => new(row, _time);

    [Theory]
    [InlineData(Attention.NeedsPermission, "attention-needs-permission")]
    [InlineData(Attention.NeedsInput, "attention-needs-input")]
    [InlineData(Attention.Error, "attention-error")]
    [InlineData(Attention.Done, "attention-done")]
    [InlineData(Attention.Working, "attention-working")]
    [InlineData(Attention.Idle, "attention-idle")]
    [InlineData(Attention.Ended, "attention-ended")]
    [InlineData(Attention.Unknown, "attention-unknown")]
    public void Attention_class(Attention attention, string cssClass)
    {
        Assert.Equal(cssClass, Item(Row(attention)).AttentionClass);
    }

    [Fact]
    public void Every_attention_has_its_own_icon_path()
    {
        var paths = Enum.GetValues<Attention>().Select(attention => Item(Row(attention)).AttentionIconPath).ToList();

        Assert.Equal(8, paths.Count);
        Assert.All(paths, path => Assert.False(string.IsNullOrWhiteSpace(path)));
        Assert.Equal(paths.Count, paths.Distinct().Count());
    }

    [Theory]
    [InlineData(ContextLevel.Ok, "context-ok")]
    [InlineData(ContextLevel.Warn, "context-warn")]
    [InlineData(ContextLevel.Critical, "context-critical")]
    [InlineData(ContextLevel.Unknown, "context-unknown")]
    public void Context_class(ContextLevel level, string cssClass)
    {
        Assert.Equal(cssClass, Item(Row(level: level)).ContextClass);
    }

    [Theory]
    [InlineData(0.734, "73.4%", 73.4)]
    [InlineData(1.5, "150%", 100.0)]
    [InlineData(0.0, "0%", 0.0)]
    [InlineData(0.5, "50%", 50.0)]
    public void Context_text_and_bar(double ratio, string text, double bar)
    {
        var item = Item(Row(ratio: ratio));

        Assert.Equal(text, item.ContextText);
        Assert.True(item.HasContext);
        Assert.Equal(bar, item.ContextBarValue, 6);
    }

    [Fact]
    public void Without_a_ratio_there_is_no_bar()
    {
        var item = Item(Row(ratio: null));

        Assert.Equal("-", item.ContextText);
        Assert.False(item.HasContext);
        Assert.Equal(0.0, item.ContextBarValue);
    }

    [Fact]
    public void Banner_flags_follow_the_banners_and_are_notified()
    {
        var vm = new SessionListViewModel(_time);
        var changed = new List<string?>();
        ((INotifyPropertyChanged)vm).PropertyChanged += (_, e) => changed.Add(e.PropertyName);

        vm.Apply(new Snapshot(SnapshotKind.DatabaseMissing, null, []));
        Assert.True(vm.ShowMonitorStopped);
        Assert.True(vm.ShowPluginMissing);
        Assert.False(vm.ShowContractMismatch);
        Assert.Contains(nameof(SessionListViewModel.ShowMonitorStopped), changed);
        Assert.Contains(nameof(SessionListViewModel.ShowPluginMissing), changed);

        vm.Apply(new Snapshot(SnapshotKind.ContractMismatch, new MonitorStatus("2.0", true, 1, true), []));
        Assert.False(vm.ShowMonitorStopped);
        Assert.False(vm.ShowPluginMissing);
        Assert.True(vm.ShowContractMismatch);
        Assert.Contains(nameof(SessionListViewModel.ShowContractMismatch), changed);
    }

    [Fact]
    public void HasError_follows_LastError_and_is_notified()
    {
        var vm = new SessionListViewModel(_time);
        Assert.False(vm.HasError);
        var changed = new List<string?>();
        ((INotifyPropertyChanged)vm).PropertyChanged += (_, e) => changed.Add(e.PropertyName);

        vm.Apply(new Snapshot(SnapshotKind.Unavailable, null, []));

        Assert.True(vm.HasError);
        Assert.Contains(nameof(SessionListViewModel.HasError), changed);
    }
}
