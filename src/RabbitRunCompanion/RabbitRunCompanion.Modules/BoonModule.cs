using System.Collections.Generic;
using RabbitRunCompanion.Statistics;
using RabbitRunCompanion.Core;

namespace RabbitRunCompanion.Modules;

public sealed class BoonModule : IOverlayModule
{
	public string Id => "boons";

	public string DisplayName => Loc.T("Boons");

	public bool IsEnabled { get; set; } = true;

	public IReadOnlyList<BoonRow> Render(OwnedStatisticsSnapshot snapshot) =>
		StatisticsProjection.LiveBoons(snapshot.Encounter);
}
