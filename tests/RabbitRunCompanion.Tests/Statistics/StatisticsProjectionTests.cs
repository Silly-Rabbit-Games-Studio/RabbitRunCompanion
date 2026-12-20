using RabbitRunCompanion.Statistics;
using Xunit;

namespace RabbitRunCompanion.Tests.Statistics;

public sealed class StatisticsProjectionTests
{
    [Fact]
    public void SnapshotProjectionPreservesTargetProfessionAndRates()
    {
        var snapshot = new EncounterSnapshot(
            Array.Empty<ActorIdentity>(),
            new[] { new CombatStat(1, "Semimira", "Ranger", "Veteran Wolf", 1840, 920) },
            new[] { new HealingStat(1, "Semimira", "Ally", "Ranger", "Water Spirit", 900, 450, 300, 150, 0) },
            Array.Empty<BoonStat>(),
            Array.Empty<NpcStat>(),
            Array.Empty<NpcStat>(),
            null,
            null,
            TimeSpan.FromSeconds(2));

        var combat = Assert.Single(StatisticsProjection.Combat(snapshot));
        var healing = Assert.Single(StatisticsProjection.Healing(snapshot));

        Assert.Equal("Semimira", combat.Player);
        Assert.Equal("Ranger", combat.Profession);
        Assert.Equal("Veteran Wolf", combat.Target);
        Assert.Equal(1840, combat.Damage);
        Assert.Equal(920, combat.Dps);
        Assert.Equal("Semimira", healing.Player);
        Assert.Equal("Ally", healing.Target);
        Assert.Equal("Water Spirit", healing.Skill);
        Assert.Equal(450, healing.Hps);
        Assert.Equal(300, healing.Barrier);
        Assert.Equal(150, healing.Bps);
    }

    [Fact]
    public void DetailedHealingListsEachHealedPlayerUnderTheirHealer()
    {
        var snapshot = new EncounterSnapshot(
            Array.Empty<ActorIdentity>(),
            Array.Empty<CombatStat>(),
            new[] { new HealingStat(1, "Semimira", "Ally", "Ranger", "Water Spirit", 900, 450, 0, 0, 100) },
            Array.Empty<BoonStat>(),
            Array.Empty<NpcStat>(),
            Array.Empty<NpcStat>(),
            null,
            null,
            TimeSpan.FromSeconds(2))
        {
            HealingTargets = new[]
            {
                new HealingTargetStat(1, "Ally", 600, 300, 0, 0, 100),
                new HealingTargetStat(1, "Semimira", 300, 150, 0, 0, 0),
                new HealingTargetStat(2, "Someone else's", 50, 25, 0, 0, 0)
            }
        };

        Assert.Single(StatisticsProjection.Healing(snapshot));
        var rows = StatisticsProjection.Healing(snapshot, showTargets: true);
        Assert.Equal(new[] { "Semimira", "   ↳ Ally", "   ↳ Semimira" }, rows.Select(x => x.Player));
        Assert.Equal(100, rows[1].DownedHealing);
    }

    [Fact]
    public void ProjectionClampsProviderTotalsToUiIntegerRange()
    {
        var snapshot = new EncounterSnapshot(
            Array.Empty<ActorIdentity>(),
            new[] { new CombatStat(1, "Player", "Ranger", "Target", long.MaxValue, 1) },
            Array.Empty<HealingStat>(),
            Array.Empty<BoonStat>(),
            Array.Empty<NpcStat>(),
            Array.Empty<NpcStat>(),
            null,
            null,
            TimeSpan.Zero);

        Assert.Equal(int.MaxValue, Assert.Single(StatisticsProjection.Combat(snapshot)).Damage);
    }
}
