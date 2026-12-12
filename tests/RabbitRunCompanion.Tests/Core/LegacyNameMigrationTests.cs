using System;
using System.IO;
using RabbitRunCompanion.Core;
using Xunit;

namespace RabbitRunCompanion.Tests.Core;

public sealed class LegacyNameMigrationTests : IDisposable
{
    private readonly string _root = Path.Combine(Path.GetTempPath(), "rabbitrun-migration-" + Guid.NewGuid().ToString("N"));

    [Fact]
    public void CopiesTheOldGw2CitadelDataOnceAndKeepsTheOldFolder()
    {
        string legacy = Path.Combine(_root, LegacyNameMigration.LegacyFolderName);
        Directory.CreateDirectory(Path.Combine(legacy, "MapCache"));
        File.WriteAllText(Path.Combine(legacy, "settings.json"), "{\"old\":true}");
        File.WriteAllText(Path.Combine(legacy, "MapCache", "tile.png"), "tile");

        Assert.True(LegacyNameMigration.MigrateDataFolder(_root));
        string current = Path.Combine(_root, LegacyNameMigration.FolderName);
        Assert.Equal("{\"old\":true}", File.ReadAllText(Path.Combine(current, "settings.json")));
        Assert.Equal("tile", File.ReadAllText(Path.Combine(current, "MapCache", "tile.png")));
        Assert.True(File.Exists(Path.Combine(legacy, "settings.json")));

        // Once the new folder has settings, new changes are never overwritten by the old ones.
        File.WriteAllText(Path.Combine(current, "settings.json"), "{\"new\":true}");
        Assert.False(LegacyNameMigration.MigrateDataFolder(_root));
        Assert.Equal("{\"new\":true}", File.ReadAllText(Path.Combine(current, "settings.json")));
    }

    [Fact]
    public void DoesNothingForANewPlayer() => Assert.False(LegacyNameMigration.MigrateDataFolder(_root));

    public void Dispose()
    {
        if (Directory.Exists(_root)) Directory.Delete(_root, recursive: true);
    }
}