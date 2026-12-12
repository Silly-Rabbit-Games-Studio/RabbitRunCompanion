using System.Collections.Generic;
using RabbitRunCompanion.Statistics;

namespace RabbitRunCompanion.Modules;

public sealed class CombatModule : IOverlayModule
{
	public string Id => "combat";

	public string DisplayName => "Combat";

	public bool IsEnabled { get; set; } = true;

	public IReadOnlyList<CombatRow> Render(OwnedStatisticsSnapshot snapshot, bool showSummons = false) =>
		StatisticsProjection.Combat(snapshot.Encounter, showSummons);
}
