namespace RabbitRunCompanion.MarkerMirror;

public static class ForegroundCapturePolicy
{
    public static bool CanCapture(
        uint foregroundProcessId,
        uint guildWars2ProcessId,
        uint companionProcessId) =>
        foregroundProcessId != 0 &&
        guildWars2ProcessId != 0 &&
        (foregroundProcessId == guildWars2ProcessId ||
         foregroundProcessId == companionProcessId);
}
