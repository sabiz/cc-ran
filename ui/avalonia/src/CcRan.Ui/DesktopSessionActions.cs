using System.Diagnostics;
using Avalonia.Controls;
using CcRan.Ui.Core;

namespace CcRan.Ui;

/// <summary>
/// 行の操作の本物。
/// <list type="bullet">
/// <item>フォルダ：なければ「フォルダが見つかりません：&lt;path&gt;」。Windows は <c>explorer.exe</c>、Mac は <c>open</c>、
/// Linux は <c>xdg-open</c> に、パスを 1 つの引数（<see cref="ProcessStartInfo.ArgumentList"/>）で渡す。終了は待たない。</item>
/// <item>コピー：<paramref name="topLevel"/> のクリップボードに入れる（待たない）。ウィンドウがなければ失敗。</item>
/// <item><paramref name="start"/> はプロセスを起動し、失敗の理由を返す（成功なら null）。テストで差し替える。</item>
/// </list>
/// </summary>
public sealed class DesktopSessionActions(Func<TopLevel?> topLevel, Func<ProcessStartInfo, string?>? start = null) : ISessionActions
{
    public bool TryOpenFolder(string path, out string? error) => throw new NotImplementedException($"start: {start is not null}");

    public bool TryCopyText(string text, out string? error) => throw new NotImplementedException($"topLevel: {topLevel is not null}");
}
