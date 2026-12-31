namespace CcRan.Ui.Core;

/// <summary>
/// 一覧の行の操作（フォルダを開く、パスをコピー）を OS に頼む部分。UI 側で実装し、テストで差し替える。
/// どちらも例外は出さず、できなければ false で、利用者に見せる理由を <c>error</c> に入れる。
/// </summary>
public interface ISessionActions
{
    /// <summary>フォルダを OS のファイルマネージャーで開く。終了は待たない。</summary>
    bool TryOpenFolder(string path, out string? error);

    /// <summary>文字をクリップボードに入れる。</summary>
    bool TryCopyText(string text, out string? error);
}
