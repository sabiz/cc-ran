using Microsoft.Extensions.Time.Testing;

namespace CcRan.Ui.Core.Tests;

/// <summary>起動の呼び出しを記録し、決めた結果を返す偽物。</summary>
internal sealed class FakeStarter(bool succeed = true, string? failure = null) : IProcessStarter
{
    public List<(string FileName, string Arguments, string WorkingDirectory)> Calls { get; } = [];

    public bool Throws { get; init; }

    public bool TryStart(string fileName, string arguments, string workingDirectory, out string? error)
    {
        Calls.Add((fileName, arguments, workingDirectory));
        if (Throws)
        {
            throw new InvalidOperationException("starter exploded");
        }

        error = succeed ? null : failure;
        return succeed;
    }
}

public sealed class DaemonLauncherTests : IDisposable
{
    private readonly string _root = Path.Combine(Path.GetTempPath(), "cc-ran-ui-tests", Guid.NewGuid().ToString("N"));

    /// <summary>
    /// 一時ディレクトリを消す。本物の起動のテストで起動したプロセスは、マーカーを書いた後もしばらく
    /// このディレクトリを作業ディレクトリとして使っている（Windows では「使用中」で消せない）ので、手放すまで待つ。
    /// </summary>
    public void Dispose()
    {
        var deadline = DateTime.UtcNow.AddSeconds(10);
        while (Directory.Exists(_root))
        {
            try
            {
                Directory.Delete(_root, recursive: true);
            }
            catch (IOException) when (DateTime.UtcNow < deadline)
            {
                Thread.Sleep(100);
            }
            catch (UnauthorizedAccessException) when (DateTime.UtcNow < deadline)
            {
                Thread.Sleep(100);
            }
        }
    }

    [Fact]
    public void Starts_cc_ran_daemon_in_data_dir()
    {
        Directory.CreateDirectory(_root);
        var starter = new FakeStarter();

        Assert.True(new DaemonLauncher(starter, _root).TryStart(out var error));

        Assert.Null(error);
        Assert.Equal([("cc-ran", "daemon", _root)], starter.Calls);
    }

    [Fact]
    public void Creates_data_dir_if_missing_but_not_the_database()
    {
        var dataDir = Path.Combine(_root, "nested", "cc-ran");

        new DaemonLauncher(new FakeStarter(), dataDir).TryStart(out _);

        Assert.True(Directory.Exists(dataDir));
        Assert.Empty(Directory.EnumerateFileSystemEntries(dataDir));
    }

    [Fact]
    public void Failure_is_reported_with_the_reason_and_the_PATH_guidance()
    {
        var starter = new FakeStarter(succeed: false, failure: "指定されたファイルが見つかりません。");

        Assert.False(new DaemonLauncher(starter, _root).TryStart(out var error));

        Assert.NotNull(error);
        Assert.Contains("指定されたファイルが見つかりません。", error);
        Assert.Contains("PATH", error);
        Assert.Contains(OperatingSystem.IsWindows() ? @"%LOCALAPPDATA%\cc-ran\bin" : "~/.local/bin", error);
    }

    [Fact]
    public void A_starter_that_throws_is_reported_not_thrown()
    {
        var starter = new FakeStarter { Throws = true };

        Assert.False(new DaemonLauncher(starter, _root).TryStart(out var error));

        Assert.Contains("starter exploded", error);
    }

    [Fact]
    public void A_data_dir_that_cannot_be_created_is_reported_and_nothing_is_started()
    {
        Directory.CreateDirectory(_root);
        var blocker = Path.Combine(_root, "blocker");
        File.WriteAllText(blocker, "x");
        var starter = new FakeStarter();

        Assert.False(new DaemonLauncher(starter, Path.Combine(blocker, "cc-ran")).TryStart(out var error));

        Assert.NotNull(error);
        Assert.Empty(starter.Calls);
    }

    [Fact]
    public void Restart_runs_cc_ran_daemon_restart_in_data_dir()
    {
        Directory.CreateDirectory(_root);
        var starter = new FakeStarter();

        Assert.True(new DaemonLauncher(starter, _root).TryRestart(out var error));

        Assert.Null(error);
        Assert.Equal([("cc-ran", "daemon restart", _root)], starter.Calls);
    }

    [Fact]
    public void Restart_creates_data_dir_if_missing_but_not_the_database()
    {
        var dataDir = Path.Combine(_root, "nested", "cc-ran");

        new DaemonLauncher(new FakeStarter(), dataDir).TryRestart(out _);

        Assert.True(Directory.Exists(dataDir));
        Assert.Empty(Directory.EnumerateFileSystemEntries(dataDir));
    }

    [Fact]
    public void Restart_failure_is_reported_with_the_reason_and_the_PATH_guidance()
    {
        var starter = new FakeStarter(succeed: false, failure: "指定されたファイルが見つかりません。");

        Assert.False(new DaemonLauncher(starter, _root).TryRestart(out var error));

        Assert.NotNull(error);
        Assert.Contains("指定されたファイルが見つかりません。", error);
        Assert.Contains("PATH", error);
        Assert.Contains(OperatingSystem.IsWindows() ? @"%LOCALAPPDATA%\cc-ran\bin" : "~/.local/bin", error);
    }

    [Fact]
    public void Restart_with_a_starter_that_throws_is_reported_not_thrown()
    {
        var starter = new FakeStarter { Throws = true };

        Assert.False(new DaemonLauncher(starter, _root).TryRestart(out var error));

        Assert.Contains("starter exploded", error);
    }

    [Fact]
    public void Real_starter_reports_missing_executable()
    {
        Directory.CreateDirectory(_root);

        Assert.False(new ProcessStarter().TryStart("cc-ran-no-such-program-" + Guid.NewGuid().ToString("N"), "daemon", _root, out var error));

        Assert.False(string.IsNullOrWhiteSpace(error));
    }

    [Fact]
    public void Real_starter_starts_a_process_in_the_working_directory()
    {
        Directory.CreateDirectory(_root);
        var marker = Path.Combine(_root, "started.txt");
        var (fileName, arguments) = OperatingSystem.IsWindows()
            ? ("cmd.exe", "/c echo started> started.txt")
            : ("/bin/sh", "-c \"echo started > started.txt\"");

        Assert.True(new ProcessStarter().TryStart(fileName, arguments, _root, out var error), error);

        var deadline = DateTime.UtcNow.AddSeconds(10);
        while (!File.Exists(marker) && DateTime.UtcNow < deadline)
        {
            Thread.Sleep(50);
        }

        Assert.True(File.Exists(marker));
    }
}

public sealed class StartDaemonCommandTests
{
    private readonly FakeTimeProvider _time = new(DateTimeOffset.FromUnixTimeMilliseconds(1_800_000_000_000));
    private static readonly string DataDir = Path.Combine(Path.GetTempPath(), "cc-ran-ui-tests", "start-daemon");

    private static Snapshot Healthy(bool daemonAlive) =>
        new(SnapshotKind.Ok, new MonitorStatus("1.0", daemonAlive, 1, true), []);

    [Fact]
    public void StartDaemonCommand_calls_the_launcher()
    {
        var starter = new FakeStarter();
        var vm = new SessionListViewModel(_time, new DaemonLauncher(starter, DataDir));

        Assert.True(vm.StartDaemonCommand.CanExecute(null));
        vm.StartDaemonCommand.Execute(null);

        Assert.Single(starter.Calls);
        Assert.Null(vm.LastError);
    }

    [Fact]
    public void Without_a_launcher_the_command_cannot_run()
    {
        var vm = new SessionListViewModel(_time);

        Assert.False(vm.StartDaemonCommand.CanExecute(null));
        vm.StartDaemonCommand.Execute(null);
        Assert.Null(vm.LastError);
    }

    [Fact]
    public void Failure_shows_in_LastError_and_success_clears_it()
    {
        var failing = new SessionListViewModel(_time, new DaemonLauncher(new FakeStarter(succeed: false, failure: "not found"), DataDir));
        failing.StartDaemonCommand.Execute(null);
        Assert.Contains("PATH", failing.LastError);

        var starter = new FakeStarterSequence(false, true);
        var vm = new SessionListViewModel(_time, new DaemonLauncher(starter, DataDir));
        vm.StartDaemonCommand.Execute(null);
        Assert.NotNull(vm.LastError);
        vm.StartDaemonCommand.Execute(null);
        Assert.Null(vm.LastError);
    }

    [Fact]
    public void A_launch_error_survives_polls_while_the_daemon_is_still_stopped()
    {
        var vm = new SessionListViewModel(_time, new DaemonLauncher(new FakeStarter(succeed: false, failure: "not found"), DataDir));
        vm.StartDaemonCommand.Execute(null);

        vm.Apply(Healthy(daemonAlive: false));

        Assert.Contains("PATH", vm.LastError);
    }

    [Fact]
    public void A_launch_error_is_cleared_once_the_daemon_is_alive()
    {
        var vm = new SessionListViewModel(_time, new DaemonLauncher(new FakeStarter(succeed: false, failure: "not found"), DataDir));
        vm.StartDaemonCommand.Execute(null);

        vm.Apply(Healthy(daemonAlive: true));

        Assert.Null(vm.LastError);
    }

    [Fact]
    public void A_read_error_is_shown_before_a_launch_error_and_the_launch_error_returns_after()
    {
        var vm = new SessionListViewModel(_time, new DaemonLauncher(new FakeStarter(succeed: false, failure: "not found"), DataDir));
        vm.StartDaemonCommand.Execute(null);

        vm.Apply(new Snapshot(SnapshotKind.Unavailable, null, []));
        Assert.Equal(SessionListViewModel.ReadErrorMessage, vm.LastError);

        vm.Apply(Healthy(daemonAlive: false));
        Assert.Contains("PATH", vm.LastError);
    }

    [Fact]
    public void LastError_change_is_notified()
    {
        var vm = new SessionListViewModel(_time, new DaemonLauncher(new FakeStarter(succeed: false, failure: "not found"), DataDir));
        var changed = new List<string?>();
        vm.PropertyChanged += (_, e) => changed.Add(e.PropertyName);

        vm.StartDaemonCommand.Execute(null);

        Assert.Contains(nameof(SessionListViewModel.LastError), changed);
    }
}

/// <summary>呼ばれるたびに、決めた順で成功と失敗を返す偽物。</summary>
internal sealed class FakeStarterSequence(params bool[] results) : IProcessStarter
{
    private int _next;

    public bool TryStart(string fileName, string arguments, string workingDirectory, out string? error)
    {
        var ok = results[Math.Min(_next++, results.Length - 1)];
        error = ok ? null : "failed";
        return ok;
    }
}

public sealed class RestartDaemonCommandTests
{
    private readonly FakeTimeProvider _time = new(DateTimeOffset.FromUnixTimeMilliseconds(1_800_000_000_000));
    private static readonly string DataDir = Path.Combine(Path.GetTempPath(), "cc-ran-ui-tests", "restart-daemon");

    private static Snapshot Healthy(bool daemonAlive) =>
        new(SnapshotKind.Ok, new MonitorStatus("1.0", daemonAlive, 1, true), []);

    [Fact]
    public void RestartDaemonCommand_runs_daemon_restart()
    {
        var starter = new FakeStarter();
        var vm = new SessionListViewModel(_time, new DaemonLauncher(starter, DataDir));

        Assert.True(vm.RestartDaemonCommand.CanExecute(null));
        vm.RestartDaemonCommand.Execute(null);

        Assert.Equal([("cc-ran", "daemon restart", DataDir)], starter.Calls);
        Assert.Null(vm.LastError);
    }

    [Fact]
    public void Without_a_launcher_the_command_cannot_run()
    {
        var vm = new SessionListViewModel(_time);

        Assert.False(vm.RestartDaemonCommand.CanExecute(null));
        vm.RestartDaemonCommand.Execute(null);
        Assert.Null(vm.LastError);
    }

    [Fact]
    public void Failure_shows_in_LastError_and_success_clears_it()
    {
        var starter = new FakeStarterSequence(false, true);
        var vm = new SessionListViewModel(_time, new DaemonLauncher(starter, DataDir));

        vm.RestartDaemonCommand.Execute(null);
        Assert.Contains("PATH", vm.LastError);

        vm.RestartDaemonCommand.Execute(null);
        Assert.Null(vm.LastError);
    }

    [Fact]
    public void A_restart_error_survives_polls_while_the_daemon_is_stopped_and_clears_once_alive()
    {
        var vm = new SessionListViewModel(_time, new DaemonLauncher(new FakeStarter(succeed: false, failure: "not found"), DataDir));
        vm.RestartDaemonCommand.Execute(null);

        vm.Apply(Healthy(daemonAlive: false));
        Assert.Contains("PATH", vm.LastError);

        vm.Apply(Healthy(daemonAlive: true));
        Assert.Null(vm.LastError);
    }

    [Fact]
    public void A_restart_error_is_notified()
    {
        var vm = new SessionListViewModel(_time, new DaemonLauncher(new FakeStarter(succeed: false, failure: "not found"), DataDir));
        var changed = new List<string?>();
        vm.PropertyChanged += (_, e) => changed.Add(e.PropertyName);

        vm.RestartDaemonCommand.Execute(null);

        Assert.Contains(nameof(SessionListViewModel.LastError), changed);
    }
}
