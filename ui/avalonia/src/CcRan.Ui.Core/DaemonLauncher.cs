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
    public bool TryStart(string fileName, string arguments, string workingDirectory, out string? error) =>
        throw new NotImplementedException();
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

    public bool TryStart(out string? error)
    {
        _ = (starter, dataDir);
        throw new NotImplementedException();
    }
}
