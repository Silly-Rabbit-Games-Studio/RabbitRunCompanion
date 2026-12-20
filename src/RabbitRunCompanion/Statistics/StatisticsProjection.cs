using System;
using System.Collections.Generic;
using System.Linq;

namespace RabbitRunCompanion.Statistics;

public static class StatisticsProjection
{
    // Owners' rows already include their pets and summons. With showSummons (the Detailed column
    // setting) each summon is also listed under its owner, like arcDPS's pet breakdown.
    public static IReadOnlyList<CombatRow> Combat(EncounterSnapshot snapshot, bool showSummons = false)
    {
        var rows = new List<CombatRow>();
        foreach (CombatStat x in snapshot.Combat)
        {
            rows.Add(new CombatRow(x.Player, x.Profession, x.Target, Clamp(x.Damage), x.Dps));
            if (!showSummons) continue;
            foreach (SummonCombatStat summon in snapshot.SummonCombat.Where(s => s.OwnerId == x.AgentId))
                rows.Add(new CombatRow("   ↳ " + summon.Stat.Player, summon.Stat.Profession, summon.Stat.Target,
                    Clamp(summon.Stat.Damage), summon.Stat.Dps));
        }
        return rows;
    }

    // One row per healer. With showTargets (the Detailed column setting) each player they healed
    // is listed under them, like the pet breakdown on ARC DAMAGE.
    public static IReadOnlyList<HealingRow> Healing(EncounterSnapshot snapshot, bool showTargets = false)
    {
        var rows = new List<HealingRow>();
        foreach (HealingStat x in snapshot.Healing)
        {
            rows.Add(new HealingRow(x.Player, x.Target, x.Profession, x.Skill,
                Clamp(x.Healing), x.Hps, Clamp(x.Barrier), x.Bps, Clamp(x.DownedHealing)));
            if (!showTargets) continue;
            foreach (HealingTargetStat t in snapshot.HealingTargets.Where(t => t.HealerId == x.AgentId))
                rows.Add(new HealingRow("   ↳ " + t.Target, t.Target, string.Empty, string.Empty,
                    Clamp(t.Healing), t.Hps, Clamp(t.Barrier), t.Bps, Clamp(t.DownedHealing)));
        }
        return rows;
    }

    // BOONS tab: one row per character with a boon up right now; the row goes when their boons do.
    public static IReadOnlyList<BoonRow> LiveBoons(EncounterSnapshot snapshot) =>
        snapshot.LiveBoons.Select(x =>
        {
            double V(string name) => x.Boons.TryGetValue(name, out double value) ? value : 0;
            return new BoonRow(x.Player, x.Profession, V("Quickness"), V("Alacrity"), V("Might"), V("Protection"),
                V("Fury"), V("Regeneration"), V("Resolution"), V("Vigor"), V("Stability"), V("Aegis"),
                V("Swiftness"), V("Resistance"));
        }).ToArray();

    public static IReadOnlyList<BoonRow> Boons(EncounterSnapshot snapshot) =>
        snapshot.Boons.Select(x => new BoonRow(
            x.Player, x.Profession, x.Quickness, x.Alacrity, x.Might, x.Protection,
            x.Fury, x.Regeneration, x.Resolution, x.Vigor, x.Stability, x.Aegis,
            x.Swiftness, x.Resistance)).ToArray();

    public static IReadOnlyList<NpcRow> Npcs(EncounterSnapshot snapshot) =>
        snapshot.Npcs.Select(x => new NpcRow(x.Name, string.Empty, x.Type, Clamp(x.DamageTaken))).ToArray();

    public static IReadOnlyList<NpcRow> Siege(EncounterSnapshot snapshot) =>
        snapshot.Siege.Select(x => new NpcRow(x.Name, string.Empty, x.Type, Clamp(x.DamageTaken))).ToArray();

    private static int Clamp(long value) => (int)Math.Clamp(value, 0, int.MaxValue);
}
