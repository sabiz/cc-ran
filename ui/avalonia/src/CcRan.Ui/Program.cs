using Avalonia;

namespace CcRan.Ui;

internal static class Program
{
    [STAThread]
    public static void Main(string[] args) =>
        BuildAvaloniaApp().StartWithClassicDesktopLifetime(args);

    public static AppBuilder BuildAvaloniaApp() =>
        AppBuilder.Configure<App>()
            .UsePlatformDetect()
            // トレイだけのアプリなので、macOS の Dock には出さない。
            .With(new MacOSPlatformOptions { ShowInDock = false })
            .LogToTrace();
}
