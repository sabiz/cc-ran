using System.Diagnostics;
using Avalonia.Controls;
using Avalonia.Input.Platform;
using CcRan.Ui.Core;

namespace CcRan.Ui;

/// <summary>
/// 行の操作の本物。
/// <list type="bullet">
/// <item>フォルダ：なければ「フォルダが見つかりません：&lt;path&gt;」。Windows は <c>explorer.exe</c>、Mac は <c>open</c>、
/// Linux は <c>xdg-open</c> に、パスを 1 つの引数で渡す（Windows は引用符で囲んだ <see cref="ProcessStartInfo.Arguments"/>、ほかは <see cref="ProcessStartInfo.ArgumentList"/>）。終了は待たない。</item>
/// <item>コピー：<paramref name="topLevel"/> のクリップボードに入れる（待たない）。ウィンドウがなければ失敗。</item>
/// <item><paramref name="start"/> はプロセスを起動し、失敗の理由を返す（成功なら null）。テストで差し替える。</item>
/// </list>
/// </summary>
public sealed class DesktopSessionActions(Func<TopLevel?> topLevel, Func<ProcessStartInfo, string?>? start = null) : ISessionActions
{
    private readonly Func<ProcessStartInfo, string?> _start = start ?? StartProcess;

    private static string FileManager =>
        OperatingSystem.IsWindows() ? "explorer.exe" : OperatingSystem.IsMacOS() ? "open" : "xdg-open";

    public bool TryOpenFolder(string path, out string? error)
    {
        if (!Directory.Exists(path))
        {
            error = "フォルダが見つかりません：" + path;
            return false;
        }

        var info = new ProcessStartInfo(FileManager) { UseShellExecute = false, CreateNoWindow = true };
        if (OperatingSystem.IsWindows())
        {
            // explorer.exe はカンマでも引数を区切る。ArgumentList は空白がないと引用符を付けないので、自分で囲む
            // （Windows のパスに " は使えない）。
            info.Arguments = "\"" + path + "\"";
        }
        else
        {
            info.ArgumentList.Add(path);
        }
        var failure = _start(info);
        error = failure is null ? null : $"フォルダを開けません：{path}（{failure}）";
        return failure is null;
    }

    public bool TryCopyText(string text, out string? error)
    {
        var clipboard = topLevel()?.Clipboard;
        if (clipboard is null)
        {
            error = "一覧ウィンドウが開いていないので、コピーできません。";
            return false;
        }

        // 待たない。失敗しても例外を表に出さない（まれで、利用者はもう一度押せばよい）。
        _ = clipboard.SetTextAsync(text).ContinueWith(task => _ = task.Exception, TaskContinuationOptions.OnlyOnFaulted);
        error = null;
        return true;
    }

    private static string? StartProcess(ProcessStartInfo info)
    {
        try
        {
            using var process = Process.Start(info);
            return process is null ? $"{info.FileName} を起動できませんでした。" : null;
        }
        catch (Exception ex)
        {
            return ex.Message;
        }
    }
}
