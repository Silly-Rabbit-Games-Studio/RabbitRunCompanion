using System.Linq;
using RabbitRunCompanion.Core;
using Xunit;

namespace RabbitRunCompanion.Tests.Core;

public sealed class CompanionPluginTests : IDisposable
{
    private readonly string _game = Path.Combine(Path.GetTempPath(), "companion-plugin-test-" + Guid.NewGuid().ToString("N"));
    private static readonly DateTimeOffset Now = new(2026, 12, 12, 7, 30, 0, TimeSpan.Zero);

    public CompanionPluginTests()
    {
        Directory.CreateDirectory(_game);
        File.WriteAllBytes(Path.Combine(_game, "Gw2-64.exe"), new byte[] { 1 });
    }

    public void Dispose()
    {
        try { Directory.Delete(_game, recursive: true); } catch (IOException) { }
    }

    [Fact]
    public void AppCarriesTheBuiltInPlugin()
    {
        byte[]? plugin = CompanionPlugin.ReadBundled();
        Assert.NotNull(plugin);
        Assert.True(plugin!.Length > 1024);
        Assert.Equal((byte)'M', plugin[0]);
        Assert.Equal((byte)'Z', plugin[1]);
    }

    [Fact]
    public void ReportsMissingGameArcDpsAndPluginState()
    {
        byte[] bundled = { 7, 7, 7 };
        Assert.Equal(CompanionPluginState.GameNotFound, CompanionPlugin.Check(Path.Combine(_game, "nope"), bundled).Plugin);

        CompanionPluginStatus empty = CompanionPlugin.Check(_game, bundled);
        Assert.False(empty.ArcDpsFound);
        Assert.Equal(CompanionPluginState.NotInstalled, empty.Plugin);

        File.WriteAllBytes(Path.Combine(_game, "d3d11.dll"), new byte[] { 2 });
        File.WriteAllBytes(Path.Combine(_game, CompanionPlugin.FileName), new byte[] { 9 });
        CompanionPluginStatus old = CompanionPlugin.Check(_game, bundled);
        Assert.True(old.ArcDpsFound);
        Assert.Equal(CompanionPluginState.DifferentVersion, old.Plugin);
    }

    [Fact]
    public void InstallsFreshThenUpdatesWithABackupAndSkipsIdenticalCopies()
    {
        string target = Path.Combine(_game, CompanionPlugin.FileName);

        Assert.Null(CompanionPlugin.Install(_game, new byte[] { 1, 2 }, () => false, Now));
        Assert.Equal(new byte[] { 1, 2 }, File.ReadAllBytes(target));

        string? backup = CompanionPlugin.Install(_game, new byte[] { 3, 4 }, () => false, Now);
        Assert.NotNull(backup);
        Assert.EndsWith(".companion-backup-20261212-073000", backup);
        Assert.Equal(new byte[] { 1, 2 }, File.ReadAllBytes(backup!));
        Assert.Equal(new byte[] { 3, 4 }, File.ReadAllBytes(target));

        Assert.Null(CompanionPlugin.Install(_game, new byte[] { 3, 4 }, () => false, Now.AddMinutes(1)));
        Assert.Equal(CompanionPluginState.UpToDate, CompanionPlugin.Check(_game, new byte[] { 3, 4 }).Plugin);
        Assert.Empty(Directory.GetFiles(_game, "*.companion-new"));
    }

    [Fact]
    public void UpdatesWhileTheGameIsRunningAndHasThePluginOpen()
    {
        string target = Path.Combine(_game, CompanionPlugin.FileName);
        File.WriteAllBytes(target, new byte[] { 4 });
        // A loaded DLL can be renamed but not overwritten; this handle behaves the same way.
        using (var loaded = new FileStream(target, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete))
        {
            string? backup = CompanionPlugin.Install(_game, new byte[] { 5 }, () => true, Now);

            Assert.NotNull(backup);
            Assert.Equal(new byte[] { 5 }, File.ReadAllBytes(target));
            Assert.Equal(4, loaded.ReadByte()); // the game keeps its old copy until it restarts
        }
        Assert.Equal(new byte[] { 4 }, File.ReadAllBytes(Directory.GetFiles(_game, "*.companion-backup-*").Single()));
        Assert.Empty(Directory.GetFiles(_game, "*.companion-new"));
    }

    [Fact]
    public void AutoUpdateReplacesAnInstalledOutdatedPluginEvenWhileTheGameRuns()
    {
        string target = Path.Combine(_game, CompanionPlugin.FileName);
        Assert.False(CompanionPlugin.TryAutoUpdate(_game, new byte[] { 5 }, () => false, Now));
        Assert.False(File.Exists(target));

        File.WriteAllBytes(target, new byte[] { 4 });
        Assert.True(CompanionPlugin.TryAutoUpdate(_game, new byte[] { 5 }, () => true, Now));
        Assert.Equal(new byte[] { 5 }, File.ReadAllBytes(target));

        Assert.True(CompanionPlugin.TryAutoUpdate(_game, new byte[] { 6 }, () => false, Now.AddMinutes(1)));
        Assert.Equal(new byte[] { 6 }, File.ReadAllBytes(target));
        Assert.False(CompanionPlugin.TryAutoUpdate(_game, new byte[] { 6 }, () => false, Now));
        Assert.False(CompanionPlugin.TryAutoUpdate(null, new byte[] { 6 }, () => false, Now));
    }
    [Fact]
    public void ReplacesTheOldGw2CitadelPluginEvenWhileItIsLoaded()
    {
        string legacy = Path.Combine(_game, CompanionPlugin.LegacyFileName);
        File.WriteAllBytes(legacy, new byte[] { 7 });
        Assert.Equal(CompanionPluginState.DifferentVersion, CompanionPlugin.Check(_game, new byte[] { 8 }).Plugin);

        using (new FileStream(legacy, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete))
            Assert.True(CompanionPlugin.TryAutoUpdate(_game, new byte[] { 8 }, () => true, Now));

        Assert.False(File.Exists(legacy)); // arcDPS will only load the new plugin
        Assert.Equal(new byte[] { 8 }, File.ReadAllBytes(Path.Combine(_game, CompanionPlugin.FileName)));
        Assert.Equal(new byte[] { 7 }, File.ReadAllBytes(Directory.GetFiles(_game, CompanionPlugin.LegacyFileName + ".companion-backup-*").Single()));
    }

    [Fact]
    public void PutsTheOldPluginBackWhenTheNewOneCannotBeInstalled()
    {
        string legacy = Path.Combine(_game, CompanionPlugin.LegacyFileName);
        File.WriteAllBytes(legacy, new byte[] { 7 });
        // Something in the way of the new file name makes the final move fail.
        Directory.CreateDirectory(Path.Combine(_game, CompanionPlugin.FileName));

        Assert.False(CompanionPlugin.TryAutoUpdate(_game, new byte[] { 8 }, () => false, Now));

        Assert.Equal(new byte[] { 7 }, File.ReadAllBytes(legacy)); // still working, and tried again next start
        Assert.Empty(Directory.GetFiles(_game, CompanionPlugin.LegacyFileName + ".companion-backup-*"));
        Assert.Empty(Directory.GetFiles(_game, "*.companion-new"));
    }
}
