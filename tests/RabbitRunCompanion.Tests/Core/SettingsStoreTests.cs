using RabbitRunCompanion.Core;
using RabbitRunCompanion.Statistics;
using Xunit;

namespace RabbitRunCompanion.Tests.Core;

public sealed class SettingsStoreTests
{
    [Theory]
    [InlineData(ColumnDetailLevel.Essential)]
    [InlineData(ColumnDetailLevel.Standard)]
    [InlineData(ColumnDetailLevel.Detailed)]
    public void ColumnDetailRoundTrips(ColumnDetailLevel level)
    {
        string path = TemporaryPath();
        try
        {
            SettingsStore.Save(new CompanionSettings(ColumnDetail: level), path);
            Assert.Equal(level, SettingsStore.LoadOrCreate(path).ColumnDetail);
        }
        finally
        {
            if (File.Exists(path)) File.Delete(path);
            string? directory = Path.GetDirectoryName(path);
            if (directory is not null && Directory.Exists(directory)) Directory.Delete(directory);
        }
    }

    [Fact]
    public void UndefinedColumnDetailFallsBackToEssential()
    {
        string path = TemporaryPath();
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            File.WriteAllText(path, """{"ColumnDetail":99}""");
            Assert.Equal(ColumnDetailLevel.Essential, SettingsStore.LoadOrCreate(path).ColumnDetail);
        }
        finally
        {
            if (File.Exists(path)) File.Delete(path);
            string? directory = Path.GetDirectoryName(path);
            if (directory is not null && Directory.Exists(directory)) Directory.Delete(directory);
        }
    }

    private static string TemporaryPath() =>
        Path.Combine(Path.GetTempPath(), $"rabbitrun-settings-{Guid.NewGuid():N}", "settings.json");
}
