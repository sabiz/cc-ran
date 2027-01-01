// アプリアイコンの .ico と .icns を書き出す。描き方（IconPainter）を変えたら、ui/avalonia で実行し直してコミットする。
//   dotnet run --project tools/CcRan.IconGen [-- <ico のパス> <icns のパス>]
// 出力先を省くと、src/CcRan.Ui/Assets/cc-ran-ui.ico と packaging/macos/cc-ran-ui.icns（カレントディレクトリからの相対）。
using CcRan.Ui.Core.Icons;

if (args.Length is not (0 or 2))
{
    Console.Error.WriteLine("使い方: dotnet run --project tools/CcRan.IconGen [-- <ico のパス> <icns のパス>]");
    return 2;
}

var icoPath = args.Length == 2 ? args[0] : Path.Combine("src", "CcRan.Ui", "Assets", "cc-ran-ui.ico");
var icnsPath = args.Length == 2 ? args[1] : Path.Combine("packaging", "macos", "cc-ran-ui.icns");

Write(icoPath, IconFiles.Ico());
Write(icnsPath, IconFiles.Icns());
return 0;

static void Write(string path, byte[] bytes)
{
    var full = Path.GetFullPath(path);
    Directory.CreateDirectory(Path.GetDirectoryName(full)!);
    File.WriteAllBytes(full, bytes);
    Console.WriteLine($"{full}（{bytes.Length:N0} バイト）");
}
