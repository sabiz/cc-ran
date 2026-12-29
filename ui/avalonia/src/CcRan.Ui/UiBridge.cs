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
    public static IDisposable Connect(DbPoller poller, SessionListViewModel vm)
    {
        void OnUpdated(Snapshot snapshot) => Dispatcher.UIThread.Post(() => vm.Apply(snapshot));
        poller.Updated += OnUpdated;
        return new Connection(() => poller.Updated -= OnUpdated);
    }

    private sealed class Connection(Action disconnect) : IDisposable
    {
        private Action? _disconnect = disconnect;

        public void Dispose() => Interlocked.Exchange(ref _disconnect, null)?.Invoke();
    }
}
