using System;
using System.Collections.Generic;
using System.Linq;
using RabbitRunCompanion.Core;

namespace RabbitRunCompanion.Map;

public static class WvwStatusFormatter
{
    public static IReadOnlyList<string> Format(WvwAccountContext? account, CompetitiveMapState state)
    {
        ArgumentNullException.ThrowIfNull(state);
        if (!state.HasLiveOwnership)
            return [Loc.T("WORLD VS. WORLD"), state.Status, Loc.F("Objectives on this map: {0}  |  Ownership unavailable", state.Objectives.Count)];

        int red = state.Objectives.Count(x => x.Owner == CompetitiveTeam.Red);
        int green = state.Objectives.Count(x => x.Owner == CompetitiveTeam.Green);
        int blue = state.Objectives.Count(x => x.Owner == CompetitiveTeam.Blue);
        var lines = new List<string> { Loc.T("WORLD VS. WORLD") };
        if (account is not null && account.MatchmakingId == state.FollowedTeamId)
        {
            lines.Add(Loc.F("{0}  |  Rank {1}", account.DisplayTeamName, account.WvwRank));
            lines.Add(Loc.F("Legacy world: {0}", account.WorldName));
            lines.Add(Loc.F("Your team: {0}  |  Match {1}", TeamName(state.AssignedTeam), state.MatchId));
        }
        else
        {
            lines.Add(Loc.F("Following {0}  |  {1}  |  Match {2}", WvwApiClient.TeamName(state.FollowedTeamId), TeamName(state.AssignedTeam), state.MatchId));
        }
        lines.Add(Loc.F("Score  R {0:N0}  G {1:N0}  B {2:N0}", state.Scores.Red, state.Scores.Green, state.Scores.Blue));
        lines.Add(Loc.F("Objectives  R {0}  G {1}  B {2}", red, green, blue));
        lines.Add(Loc.T("Live players: visible Guild Wars 2 map icons only"));
        return lines;
    }

    public static string TeamName(CompetitiveTeam team) => team switch
    {
        CompetitiveTeam.Red => Loc.T("RED"),
        CompetitiveTeam.Green => Loc.T("GREEN"),
        CompetitiveTeam.Blue => Loc.T("BLUE"),
        _ => Loc.T("UNASSIGNED")
    };
}
