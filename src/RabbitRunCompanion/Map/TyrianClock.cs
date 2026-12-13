using System;
using RabbitRunCompanion.Core;

namespace RabbitRunCompanion.Map;

public static class TyrianClock
{
    public static string GetPhase(DateTimeOffset utc)
    {
        double minute = utc.UtcDateTime.TimeOfDay.TotalMinutes % 120d;
        if (minute < 5) return Loc.T("Dawn");
        if (minute < 75) return Loc.T("Day");
        if (minute < 80) return Loc.T("Dusk");
        return Loc.T("Night");
    }
}
