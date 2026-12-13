using RabbitRunCompanion.Statistics;
using Xunit;

namespace RabbitRunCompanion.Tests.Statistics;

public sealed class ActorIdentityResolverTests
{
    [Theory]
    [InlineData("Area")]
    [InlineData("0")]
    [InlineData("")]
    [InlineData("   ")]
    public void HostilePlaceholderNamesBecomeEnemy(string name)
    {
        var resolver = new ActorIdentityResolver();
        resolver.SetLocalTeam(1);

        var result = resolver.Resolve(AgentObservation.Player(20, name, team: 2));

        Assert.Equal("Enemy", result.DisplayName);
        Assert.False(result.IsFriendly);
    }

    [Fact]
    public void FriendlySuppliedNameIsPreserved()
    {
        var resolver = new ActorIdentityResolver();
        resolver.SetLocalTeam(1);

        var result = resolver.Resolve(AgentObservation.Player(21, "Raven Aeirikson", team: 1));

        Assert.Equal("Raven Aeirikson", result.DisplayName);
        Assert.True(result.IsFriendly);
    }
}
