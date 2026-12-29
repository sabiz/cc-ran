using Avalonia.Threading;
using CcRan.Ui.Core;

namespace CcRan.Ui;

/// <summary>Core と UI スレッドのつなぎ。</summary>
public static class UiBridge
{
    /// <summary>
    /// <see cref="DbPoller.Updated"/>（タイマーのスレッドから来る）を、<see cref="Dispatcher.UIThread"/> に Post して
    /// <see cref="SessionListViewModel.Apply"/> に渡す。返した値を Dispose すると、つなぎを外す。
    /// </summary>
    public static IDisposable Connect(DbPoller poller, SessionListViewModel vm) => throw new NotImplementedException();
}
