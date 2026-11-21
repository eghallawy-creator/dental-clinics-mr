using Dental.Api;
using Xunit;

public sealed class LabCaseRulesTests
{
    static CreateLabCase Sample(int? tooth = 36, decimal fee = 450m) =>
        new(Guid.NewGuid(), "DEMO LAB", "Synthetic crown", tooth,
            "A2", fee, null, "FAKE");

    [Fact]
    public void ValidSyntheticOrder() => Assert.True(LabCaseRules.ValidCreate(Sample()));

    [Theory]
    [InlineData(99)]
    [InlineData(10)]
    [InlineData(0)]
    public void InvalidToothRejected(int fdi) =>
        Assert.False(LabCaseRules.ValidCreate(Sample(fdi)));

    [Fact]
    public void InvalidAmountRejected()
    {
        Assert.False(LabCaseRules.ValidCreate(Sample(fee: -1)));
        Assert.False(LabCaseRules.ValidCreate(Sample(fee: 10.123m)));
        Assert.False(LabCaseRules.ValidCreate(Sample(fee: 100000001m)));
    }

    [Fact]
    public void EmptyAndOversizeInputRejected()
    {
        Assert.False(LabCaseRules.ValidCreate(Sample() with { LabName = "  " }));
        Assert.False(LabCaseRules.ValidCreate(Sample() with { CaseType = new string('X', 121) }));
        Assert.False(LabCaseRules.ValidCreate(Sample() with { OperationId = Guid.Empty }));
    }

    [Theory]
    [InlineData("sent", "in_lab", true)]
    [InlineData("sent", "received", true)]
    [InlineData("in_lab", "received", true)]
    [InlineData("received", "seated", true)]
    [InlineData("in_lab", "cancelled", true)]
    [InlineData("received", "cancelled", false)]
    [InlineData("seated", "sent", false)]
    [InlineData("cancelled", "in_lab", false)]
    [InlineData("sent", "seated", false)]
    [InlineData("sent", "sent", false)]
    public void EnforcesStateMachine(string before, string after, bool expected) =>
        Assert.Equal(expected, LabCaseRules.MayTransition(before, after));
}
