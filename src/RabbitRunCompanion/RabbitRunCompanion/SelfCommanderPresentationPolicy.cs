using RabbitRunCompanion.Core;
using RabbitRunCompanion.MarkerMirror;

namespace RabbitRunCompanion;

public static class SelfCommanderPresentationPolicy
{
    public static bool ShouldShow(MumbleState state, VisibleMarkerSettings settings) =>
        state.IsConnected &&
        state.IsCommander &&
        settings.Enabled &&
        settings.Commanders;
}
