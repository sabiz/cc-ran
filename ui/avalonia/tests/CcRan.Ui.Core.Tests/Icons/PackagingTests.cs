namespace CcRan.Ui.Core.Tests.Icons;

public sealed class PackagingTests
{
    private static string MacOs(string name) => Path.Combine(Contract.ContractPaths.Root, "ui", "avalonia", "packaging", "macos", name);

    [Fact]
    public void Info_plist_points_to_the_icon()
    {
        var plist = File.ReadAllText(MacOs("Info.plist"));
        Assert.Matches(@"<key>CFBundleIconFile</key>\s*<string>cc-ran-ui</string>", plist);
    }

    [Fact]
    public void App_bundle_script_copies_the_icon() =>
        Assert.Contains("cc-ran-ui.icns", File.ReadAllText(MacOs("build-app.sh")));
}
