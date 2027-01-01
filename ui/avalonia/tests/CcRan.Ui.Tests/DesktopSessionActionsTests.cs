using System.Diagnostics;
using Avalonia.Controls;
using Avalonia.Headless.XUnit;
using Avalonia.Input.Platform;
using Avalonia.Threading;

namespace CcRan.Ui.Tests;

/// <summary>行の操作の本物（フォルダを開く、パスをコピー）。プロセスの起動は差し替えて、実際には開かない。</summary>
public sealed class DesktopSessionActionsTests : IDisposable
{
    private readonly string _folder = Path.Combine(Path.GetTempPath(), "cc-ran-tests", Guid.NewGuid().ToString("N"), "フォルダ と 空白");
    private readonly List<ProcessStartInfo> _started = [];

    public DesktopSessionActionsTests() => Directory.CreateDirectory(_folder);

    public void Dispose() => Directory.Delete(Path.GetDirectoryName(_folder)!, recursive: true);

    private DesktopSessionActions Make(string? startFailure = null, Func<TopLevel?>? topLevel = null) =>
        new(topLevel ?? (() => null), info =>
        {
            _started.Add(info);
            return startFailure;
        });

    private static string ExpectedFileManager() =>
        OperatingSystem.IsWindows() ? "explorer.exe" : OperatingSystem.IsMacOS() ? "open" : "xdg-open";

    [Fact]
    public void Existing_folder_is_opened_with_the_platform_file_manager()
    {
        var opened = Make().TryOpenFolder(_folder, out var error);

        Assert.True(opened);
        Assert.Null(error);
        var info = Assert.Single(_started);
        Assert.Equal(ExpectedFileManager(), info.FileName);
        AssertPassedAsOneArgument(_folder, info);
    }

    [Fact]
    public void Folder_with_a_comma_is_opened_as_one_path()
    {
        var folder = Path.Combine(_folder, "a,b");
        Directory.CreateDirectory(folder);

        var opened = Make().TryOpenFolder(folder, out var error);

        Assert.True(opened);
        Assert.Null(error);
        AssertPassedAsOneArgument(folder, Assert.Single(_started));
    }

    /// <summary>
    /// パスを 1 つの引数のまま渡す。explorer.exe はカンマでも引数を区切るので、Windows では空白がなくても必ず引用符で囲む
    /// （.NET の ArgumentList は空白がなければ囲まない）。ほかの OS は ArgumentList で渡す。
    /// </summary>
    private static void AssertPassedAsOneArgument(string path, ProcessStartInfo info)
    {
        if (OperatingSystem.IsWindows())
        {
            Assert.Equal("\"" + path + "\"", info.Arguments);
            Assert.Empty(info.ArgumentList);
        }
        else
        {
            Assert.Equal([path], info.ArgumentList);
            Assert.True(string.IsNullOrEmpty(info.Arguments));
        }
    }

    [Fact]
    public void Missing_folder_is_reported_without_starting_anything()
    {
        var missing = Path.Combine(_folder, "ない");

        var opened = Make().TryOpenFolder(missing, out var error);

        Assert.False(opened);
        Assert.Equal("フォルダが見つかりません：" + missing, error);
        Assert.Empty(_started);
    }

    [Fact]
    public void Start_failure_is_reported()
    {
        var opened = Make(startFailure: "起動できません").TryOpenFolder(_folder, out var error);

        Assert.False(opened);
        Assert.NotNull(error);
        Assert.Contains("起動できません", error);
    }

    [Fact]
    public void Copy_without_a_window_fails_with_a_reason()
    {
        var copied = Make().TryCopyText("/work/a", out var error);

        Assert.False(copied);
        Assert.False(string.IsNullOrWhiteSpace(error));
    }

    [AvaloniaFact]
    public async Task Copy_puts_the_text_on_the_clipboard()
    {
        var window = new Window();
        window.Show();
        var actions = Make(topLevel: () => window);

        var copied = actions.TryCopyText("/work/a", out var error);
        Dispatcher.UIThread.RunJobs();

        Assert.True(copied);
        Assert.Null(error);
        Assert.Equal("/work/a", await window.Clipboard!.TryGetTextAsync());
        window.Close();
    }
}
