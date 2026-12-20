using System;
using System.Collections.Generic;

namespace RabbitRunCompanion.Statistics;

public sealed record CombatStat(
    ulong AgentId, string Player, string Profession, string Target, long Damage, double Dps);

// One row per healer. Target and Skill are who they healed most and their biggest healing skill.
public sealed record HealingStat(
    ulong AgentId, string Player, string Target, string Profession, string Skill,
    long Healing, double Hps, long Barrier, double Bps, long DownedHealing);

// How much one healer healed one player, for the Detailed breakdown under each healer.
public sealed record HealingTargetStat(
    ulong HealerId, string Target, long Healing, double Hps, long Barrier, double Bps, long DownedHealing);

public sealed record BoonStat(
    ulong AgentId, string Player, string Profession,
    double Quickness, double Alacrity, double Might, double Protection,
    double Fury, double Regeneration, double Resolution, double Vigor,
    double Stability, double Aegis, double Swiftness, double Resistance);

public sealed record SummonCombatStat(ulong OwnerId, CombatStat Stat);

public sealed record LiveBoonStat(
    ulong AgentId, string Player, string Profession, IReadOnlyDictionary<string, double> Boons);

public sealed record NpcStat(ulong AgentId, string Name, string Type, long DamageTaken);

public sealed record EncounterSnapshot(
    IReadOnlyList<ActorIdentity> Agents,
    IReadOnlyList<CombatStat> Combat,
    IReadOnlyList<HealingStat> Healing,
    IReadOnlyList<BoonStat> Boons,
    IReadOnlyList<NpcStat> Npcs,
    IReadOnlyList<NpcStat> Siege,
    DateTimeOffset? StartedAt,
    DateTimeOffset? LastActivityAt,
    TimeSpan Duration)
{
    public IReadOnlyList<RealTimeEntry> RealTime { get; init; } = Array.Empty<RealTimeEntry>();
    public IReadOnlySet<string> ActiveBoons { get; init; } = new HashSet<string>();
    public IReadOnlyList<LiveBoonStat> LiveBoons { get; init; } = Array.Empty<LiveBoonStat>();
    // Each pet's/summon's own damage (already included in its owner's Combat row), for the Detailed view.
    public IReadOnlyList<SummonCombatStat> SummonCombat { get; init; } = Array.Empty<SummonCombatStat>();
    public IReadOnlyList<HealingTargetStat> HealingTargets { get; init; } = Array.Empty<HealingTargetStat>();
}
