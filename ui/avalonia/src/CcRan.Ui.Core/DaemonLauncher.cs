using System.Diagnostics;

namespace CcRan.Ui.Core;

/// <summary>プロセスを起動する部分（テストで差し替える）。</summary>
public interface IProcessStarter
{
    /// <summary>起動できれば true。できなければ false で、理由を <paramref name="error"/> に入れる。例外は出さない。</summary>
    bool TryStart(string fileName, string arguments, string workingDirectory, out string? error);
}

/// <summary>
/// 本物の起動。<c>UseShellExecute = false</c>、<c>CreateNoWindow = true</c> の <see cref="Process.Start(ProcessStartInfo)"/> で、
/// <paramref name="fileName"/> を PATH から探す（Windows では <c>.exe</c> を補う）。終了は待たない。
/// </summary>
public sealed class ProcessStarter : IProcessStarter
{
    public bool TryStart(string fileName, string arguments, string workingDirectory, out string? error)
    {
        try
        {
            using var process = Process.Start(new ProcessStartInfo(fileName, arguments)
            {
                UseShellExecute = false,
                CreateNoWindow = true,
                WorkingDirectory = workingDirectory,
            });
            if (process is null)
            {
                error = $"{fileName} を起動できませんでした。";
                return false;
            }

            error = null;
            return true;
        }
        catch (Exception ex)
        {
            // 見つからない（Win32Exception）、作業ディレクトリがないなど。
            error = ex.Message;
            return false;
        }
    }
}

/// <summary>
/// 「daemon を起動」（spec §7.1）。<c>cc-ran daemon</c> を、作業ディレクトリ = データディレクトリで起動する。
/// <list type="bullet">
/// <item>データディレクトリがなければ作る（daemon の作業ディレクトリのため）。DB は作らない。</item>
/// <item>失敗しても例外は出さない。<c>error</c> に理由と、cc-ran を置く場所と PATH の案内を入れる。</item>
/// <item>daemon は単一起動のロックを持つので、すでに動いていても起動してよい（すぐに終わる）。</item>
/// </list>
/// </summary>
public sealed class DaemonLauncher(IProcessStarter starter, string dataDir)
{
    /// <summary>起動するコマンド。</summary>
    public const string FileName = "cc-ran";

    /// <summary>コマンドの引数。</summary>
    public const string Arguments = "daemon";

    /// <summary>「daemon を再起動」の引数（<c>cc-ran daemon restart</c>）。</summary>
    public const string RestartArguments = "daemon restart";

    /// <summary>cc-ran を置く場所（spec §6.1）。</summary>
    private static string InstallPlace => OperatingSystem.IsWindows() ? @"%LOCALAPPDATA%\cc-ran\bin" : "~/.local/bin";

    public bool TryStart(out string? error) => TryRun(Arguments, out error);

    /// <summary>「daemon を再起動」。<c>cc-ran daemon restart</c> を、<see cref="TryStart"/> と同じ方法で起動する（終わるのは待たない）。</summary>
    public bool TryRestart(out string? error) => TryRun(RestartArguments, out error);

    private bool TryRun(string arguments, out string? error)
    {
        try
        {
            Directory.CreateDirectory(dataDir);
        }
        catch (Exception ex)
        {
            error = $"データディレクトリ {dataDir} を作れません（{ex.Message}）。";
            return false;
        }

        string? reason;
        try
        {
            if (starter.TryStart(FileName, arguments, dataDir, out reason))
            {
                error = null;
                return true;
            }
        }
        catch (Exception ex)
        {
            reason = ex.Message;
        }

        error = $"cc-ran {arguments} を起動できません（{reason}）。cc-ran を {InstallPlace} に置いて、PATH に追加してください。";
        return false;
    }
}
