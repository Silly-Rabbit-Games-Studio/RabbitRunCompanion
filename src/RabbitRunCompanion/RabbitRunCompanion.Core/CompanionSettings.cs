using RabbitRunCompanion.MarkerMirror;
using RabbitRunCompanion.Statistics;

namespace RabbitRunCompanion.Core;

public sealed record CompanionSettings
{
    private VisibleMarkerSettings? _visibleMarkers = new();

    public CompanionSettings(
        bool ClickThrough = true,
        double Opacity = 0.92,
        string Profile = "Default",
        VisibleMarkerSettings? VisibleMarkers = null,
        ColumnDetailLevel ColumnDetail = ColumnDetailLevel.Essential)
    {
        this.ClickThrough = ClickThrough;
        this.Opacity = Opacity;
        this.Profile = Profile;
        this.VisibleMarkers = VisibleMarkers ?? new VisibleMarkerSettings();
        this.ColumnDetail = ColumnDetail;
    }

    public bool ClickThrough { get; init; }
    public double Opacity { get; init; }
    public string Profile { get; init; }
    public ColumnDetailLevel ColumnDetail { get; init; }
    public CombatChatRegion? PersonalChatRegion { get; init; }
    public int WvwFollowTeamId { get; init; }
    /// <summary>Game folder where the player installed the Rabbit Run Companion plugin; kept up to date automatically.</summary>
    public string? PluginGameFolder { get; init; }
    /// <summary>On-screen language code (en, de, fr, es, zh); empty follows the PC's Windows language.</summary>
    public string Language { get; init; } = "";
    public VisibleMarkerSettings VisibleMarkers
    {
        get => _visibleMarkers ?? new VisibleMarkerSettings();
        init => _visibleMarkers = value ?? new VisibleMarkerSettings();
    }
}
