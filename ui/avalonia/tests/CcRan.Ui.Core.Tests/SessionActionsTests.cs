using Microsoft.Extensions.Time.Testing;

namespace CcRan.Ui.Core.Tests;

/// <summary>行の操作を記録する偽物。<see cref="OpenError"/>、<see cref="CopyError"/> を入れると失敗する。</summary>
internal sealed class RecordingActions : ISessionActions
{
    public List<string> Opened { get; } = [];

    public List<string> Copied { get; } = [];

    public string? OpenError { get; set; }

    public string? CopyError { get; set; }

    public bool TryOpenFolder(string path, out string? error)
    {
        Opened.Add(path);
        error = OpenError;
        return error is null;
    }

    public bool TryCopyText(string text, out string? error)
    {
        Copied.Add(text);
        error = CopyError;
        return error is null;
    }
}

/// <summary>行の操作：左クリックと右クリックのメニューの「フォルダを開く」「パスをコピー」。</summary>
public sealed class SessionActionsTests
{
    private const long Now = 1_800_000_100_000;

    private readonly FakeTimeProvider _time = new(DateTimeOffset.FromUnixTimeMilliseconds(Now));

    private static readonly MonitorStatus Healthy = new("1.0", DaemonAlive: true, DaemonHeartbeatAt: Now, HooksSeen: true);

    private static SessionRow Row(string id, string? cwd) =>
        new(id, "local", id, cwd, SessionKind.Interactive, Attention.Working, Now, null, null, null,
            ContextLevel.Ok, WindowSource.Builtin, "claude-opus-5-5", Now, 0);

    private static Snapshot Ok(params SessionRow[] rows) => new(SnapshotKind.Ok, Healthy, rows);

    private SessionListViewModel Make(RecordingActions? actions, params SessionRow[] rows)
    {
        var vm = new SessionListViewModel(_time, actions: actions);
        vm.Apply(Ok(rows));
        return vm;
    }

    [Fact]
    public void Open_folder_command_opens_the_rows_cwd()
    {
        var actions = new RecordingActions();
        var vm = Make(actions, Row("a", "/work/a"), Row("b", "/work/b"));

        Assert.True(vm.Sessions[1].OpenFolderCommand.CanExecute(null));
        vm.Sessions[1].OpenFolderCommand.Execute(null);

        Assert.Equal(["/work/b"], actions.Opened);
        Assert.Empty(actions.Copied);
    }

    [Fact]
    public void Copy_path_command_copies_the_rows_cwd()
    {
        var actions = new RecordingActions();
        var vm = Make(actions, Row("a", "/work/a"), Row("b", "/work/b"));

        Assert.True(vm.Sessions[0].CopyPathCommand.CanExecute(null));
        vm.Sessions[0].CopyPathCommand.Execute(null);

        Assert.Equal(["/work/a"], actions.Copied);
        Assert.Empty(actions.Opened);
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    public void Commands_cannot_run_without_a_cwd(string? cwd)
    {
        var actions = new RecordingActions();
        var vm = Make(actions, Row("a", cwd));
        var item = vm.Sessions[0];

        Assert.False(item.OpenFolderCommand.CanExecute(null));
        Assert.False(item.CopyPathCommand.CanExecute(null));
        vm.OpenFolder(item);
        vm.CopyPath(item);

        Assert.Empty(actions.Opened);
        Assert.Empty(actions.Copied);
        Assert.Null(vm.LastError);
    }

    [Fact]
    public void Commands_cannot_run_without_actions()
    {
        var vm = Make(null, Row("a", "/work/a"));
        var item = vm.Sessions[0];

        Assert.False(item.OpenFolderCommand.CanExecute(null));
        Assert.False(item.CopyPathCommand.CanExecute(null));
        vm.OpenFolder(item);
        vm.CopyPath(item);

        Assert.Null(vm.LastError);
    }

    [Fact]
    public void Item_without_owner_cannot_run()
    {
        var item = new SessionItemViewModel(Row("a", "/work/a"), _time);

        Assert.False(item.OpenFolderCommand.CanExecute(null));
        Assert.False(item.CopyPathCommand.CanExecute(null));
    }

    [Fact]
    public void Open_failure_shows_in_LastError_until_the_next_success()
    {
        var actions = new RecordingActions { OpenError = "フォルダが見つかりません：/work/a" };
        var vm = Make(actions, Row("a", "/work/a"));
        var changed = new List<string?>();
        vm.PropertyChanged += (_, e) => changed.Add(e.PropertyName);

        vm.Sessions[0].OpenFolderCommand.Execute(null);

        Assert.Equal("フォルダが見つかりません：/work/a", vm.LastError);
        Assert.True(vm.HasError);
        Assert.Contains(nameof(SessionListViewModel.LastError), changed);
        Assert.Contains(nameof(SessionListViewModel.HasError), changed);

        actions.OpenError = null;
        vm.Sessions[0].OpenFolderCommand.Execute(null);

        Assert.Null(vm.LastError);
        Assert.False(vm.HasError);
    }

    [Fact]
    public void Copy_failure_shows_in_LastError_and_an_open_success_clears_it()
    {
        var actions = new RecordingActions { CopyError = "コピーできません。" };
        var vm = Make(actions, Row("a", "/work/a"));

        vm.Sessions[0].CopyPathCommand.Execute(null);
        Assert.Equal("コピーできません。", vm.LastError);

        vm.Sessions[0].OpenFolderCommand.Execute(null);
        Assert.Null(vm.LastError);
    }

    [Fact]
    public void Action_error_survives_a_new_snapshot()
    {
        var actions = new RecordingActions { OpenError = "フォルダが見つかりません：/work/a" };
        var vm = Make(actions, Row("a", "/work/a"));

        vm.Sessions[0].OpenFolderCommand.Execute(null);
        vm.Apply(Ok(Row("a", "/work/a")));

        Assert.Equal("フォルダが見つかりません：/work/a", vm.LastError);
    }

    [Fact]
    public void Read_error_takes_priority_over_an_action_error()
    {
        var actions = new RecordingActions { OpenError = "フォルダが見つかりません：/work/a" };
        var vm = Make(actions, Row("a", "/work/a"));
        vm.Sessions[0].OpenFolderCommand.Execute(null);

        vm.Apply(new Snapshot(SnapshotKind.Unavailable, null, []));
        Assert.Equal(SessionListViewModel.ReadErrorMessage, vm.LastError);

        vm.Apply(Ok(Row("a", "/work/a")));
        Assert.Equal("フォルダが見つかりません：/work/a", vm.LastError);
    }

    [Fact]
    public void Launch_error_takes_priority_over_an_action_error()
    {
        var dataDir = Path.Combine(Path.GetTempPath(), "cc-ran-tests", Guid.NewGuid().ToString("N"));
        try
        {
            var actions = new RecordingActions { OpenError = "フォルダが見つかりません：/work/a" };
            var launcher = new DaemonLauncher(new FakeStarter(succeed: false, failure: "起動の失敗"), dataDir);
            var vm = new SessionListViewModel(_time, launcher, actions);
            vm.Apply(new Snapshot(SnapshotKind.Ok, Healthy with { DaemonAlive = false }, [Row("a", "/work/a")]));

            vm.Sessions[0].OpenFolderCommand.Execute(null);
            vm.StartDaemonCommand.Execute(null);

            Assert.NotNull(vm.LastError);
            Assert.Contains("起動の失敗", vm.LastError);
        }
        finally
        {
            if (Directory.Exists(dataDir))
            {
                Directory.Delete(dataDir, recursive: true);
            }
        }
    }
}
