namespace RabbitRunCompanion.Modules;

public interface IOverlayModule
{
	string Id { get; }

	string DisplayName { get; }

	bool IsEnabled { get; set; }
}
