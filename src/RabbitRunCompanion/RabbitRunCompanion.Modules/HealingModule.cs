using System.Collections.Generic;
using RabbitRunCompanion.Statistics;
using RabbitRunCompanion.Core;

namespace RabbitRunCompanion.Modules;

public sealed class HealingModule : IOverlayModule
{
	public string Id => "healing";

	public string DisplayName => Loc.T("Healing");

	public bool IsEnabled { get; set; } = true;

	public IReadOnlyList<HealingRow> Render(OwnedStatisticsSnapshot snapshot, bool showTargets = false) =>
		StatisticsProjection.Healing(snapshot.Encounter, showTargets);
}
