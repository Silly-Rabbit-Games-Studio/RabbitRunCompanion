using RabbitRunCompanion.Core;
namespace RabbitRunCompanion.Modules;

public sealed class NavigationModule : IOverlayModule
{
	public string Id => "navigation";

	public string DisplayName => Loc.T("Navigation");

	public bool IsEnabled { get; set; } = true;
}
