namespace CcRan.Ui.Core;

/// <summary>cc-ran のデータディレクトリ（spec §5.1）。監視側の <c>paths.dataDir</c> と同じ規則。</summary>
public static class DataDirectory
{
    /// <summary>
    /// データディレクトリのパス。ファイルシステムには触らない。
    /// <list type="bullet">
    /// <item><c>CC_RAN_HOME</c> が空でなければ、その値をそのまま使う。</item>
    /// <item>Windows：<c>%LOCALAPPDATA%\cc-ran</c>。<c>LOCALAPPDATA</c> がないか空なら <c>&lt;homeDir&gt;\AppData\Local\cc-ran</c>。</item>
    /// <item>macOS：<c>&lt;homeDir&gt;/Library/Application Support/cc-ran</c>。</item>
    /// <item>区切りは <paramref name="isWindows"/> で決める（実行中の OS ではない）。</item>
    /// </list>
    /// </summary>
    public static string Resolve(Func<string, string?> getEnv, bool isWindows, string homeDir)
    {
        var ccRanHome = getEnv("CC_RAN_HOME");
        if (!string.IsNullOrEmpty(ccRanHome))
        {
            return ccRanHome;
        }

        if (!isWindows)
        {
            return homeDir.TrimEnd('/') + "/Library/Application Support/cc-ran";
        }

        var localAppData = getEnv("LOCALAPPDATA");
        var baseDir = string.IsNullOrEmpty(localAppData) ? homeDir.TrimEnd('\\') + @"\AppData\Local" : localAppData.TrimEnd('\\');
        return baseDir + @"\cc-ran";
    }

    /// <summary><c>&lt;dataDir&gt;/cc-ran.db</c>（区切りは実行中の OS のもの）。</summary>
    public static string DatabasePath(string dataDir) => Path.Combine(dataDir, "cc-ran.db");
}
