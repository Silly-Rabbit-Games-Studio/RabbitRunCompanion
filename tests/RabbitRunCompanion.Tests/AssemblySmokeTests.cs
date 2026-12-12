using Xunit;

namespace RabbitRunCompanion.Tests;

public sealed class AssemblySmokeTests
{
    [Fact]
    public void OverlayAssemblyLoads() =>
        Assert.NotNull(typeof(RabbitRunCompanion.StatisticsWindow).Assembly);

    [Fact]
    public void UpdateStatusWindowShipsInTheOverlayAssembly() =>
        Assert.Equal(
            typeof(RabbitRunCompanion.OverlayWindow).Assembly,
            typeof(RabbitRunCompanion.UpdateStatusWindow).Assembly);

    [Fact]
    public void UpdateStatusUsesCompleteNotificationIdentityForToasts()
    {
        var first = RabbitRunCompanion.Updates.UpdateNotification.ForActionRequired("First action");
        var changed = RabbitRunCompanion.Updates.UpdateNotification.ForActionRequired("Second action");

        Assert.True(RabbitRunCompanion.UpdateStatusWindow.ShouldShowTransition(first, changed));
        Assert.False(RabbitRunCompanion.UpdateStatusWindow.ShouldShowTransition(changed, changed with { }));
    }

    [Fact]
    public void UpdateStatusToastsAnUnacknowledgedDurableResultAfterRestart()
    {
        var installed = RabbitRunCompanion.Updates.UpdateNotification.ForInstalled();

        Assert.True(RabbitRunCompanion.UpdateStatusWindow.ShouldShowTransition(
            previous: null,
            installed,
            hasUnacknowledgedResult: true));
    }

    [Fact]
    public void CompatibilityWarningStaysPersistentWhileResultUsesToastChannel()
    {
        var pending = RabbitRunCompanion.Updates.UpdateNotification.ForCompatibility(
            RabbitRunCompanion.Updates.CompatibilityDecision.ForUnknownBuild(170002));
        var result = RabbitRunCompanion.Updates.UpdateNotification.ForRolledBack();

        Assert.Same(result, RabbitRunCompanion.UpdateStatusWindow.SelectTransition(null, pending, result));
        Assert.Equal(RabbitRunCompanion.Updates.UpdateNotificationKind.CompatibilityPending, pending.Kind);
    }
}
