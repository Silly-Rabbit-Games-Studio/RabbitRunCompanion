using System;
using System.IO;
using System.Text.Json;
using RabbitRunCompanion.Core;
using RabbitRunCompanion.MarkerMirror;
using Xunit;

namespace RabbitRunCompanion.Tests.MarkerMirror;

public sealed class VisibleMarkerSettingsTests
{
    [Fact]
    public void DefaultsToDisabledBalancedCaptureWithMarkerKindsEnabled()
    {
        var settings = new VisibleMarkerSettings();

        Assert.False(settings.Enabled);
        Assert.Equal(TimeSpan.FromMilliseconds(200), settings.CaptureInterval);
        Assert.True(settings.Commanders);
        Assert.True(settings.PartyAndSquad);
        Assert.True(settings.Mentors);
        Assert.True(settings.SquadMarkers);
    }

    [Theory]
    [InlineData(MarkerCaptureRate.Low, 500)]
    [InlineData(MarkerCaptureRate.Balanced, 200)]
    [InlineData(MarkerCaptureRate.Smooth, 100)]
    public void CaptureRateSelectsSafeCaptureInterval(MarkerCaptureRate rate, int milliseconds)
    {
        var settings = new VisibleMarkerSettings(Rate: rate);

        Assert.Equal(TimeSpan.FromMilliseconds(milliseconds), settings.CaptureInterval);
    }

    [Fact]
    public void SerializationContainsConfigurationButNotDerivedCaptureState()
    {
        string json = JsonSerializer.Serialize(new VisibleMarkerSettings(Enabled: true, Rate: MarkerCaptureRate.Smooth));

        Assert.Contains("\"Enabled\":true", json);
        Assert.Contains("\"Rate\":2", json);
        Assert.DoesNotContain("CaptureInterval", json);
        Assert.DoesNotContain("Frame", json);
        Assert.DoesNotContain("Position", json);
    }

    [Fact]
    public void LegacySettingsLoadUsesDisabledVisibleMarkerDefaults()
    {
        string path = Path.GetTempFileName();
        try
        {
            File.WriteAllText(path, "{\"ClickThrough\":false,\"Opacity\":0.5,\"Profile\":\"Legacy\"}");

            CompanionSettings settings = SettingsStore.LoadOrCreate(path);

            Assert.False(settings.VisibleMarkers.Enabled);
            Assert.Equal(TimeSpan.FromMilliseconds(200), settings.VisibleMarkers.CaptureInterval);
        }
        finally
        {
            File.Delete(path);
        }
    }

    [Fact]
    public void SettingsStorePersistsOnlyVisibleMarkerConfiguration()
    {
        string path = Path.GetTempFileName();
        try
        {
            SettingsStore.Save(new CompanionSettings(VisibleMarkers: new VisibleMarkerSettings(Enabled: true, Rate: MarkerCaptureRate.Smooth)), path);
            string json = File.ReadAllText(path);

            Assert.Contains("\"Enabled\": true", json);
            Assert.Contains("\"Rate\": 2", json);
            Assert.DoesNotContain("CaptureInterval", json);
            Assert.DoesNotContain("Frame", json);
            Assert.DoesNotContain("Position", json);
        }
        finally
        {
            File.Delete(path);
        }
    }
}
