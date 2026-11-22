using Dental.Api;
using Xunit;

namespace Dental.Api.Tests;

public sealed class AppointmentWorkflowRulesTests
{
    [Theory]
    [InlineData("scheduled", true)]
    [InlineData("checked_in", false)]
    [InlineData("completed", false)]
    [InlineData("cancelled", false)]
    public void CheckInOnlyFromScheduled(string state, bool allowed)
    {
        Assert.Equal(allowed, AppointmentWorkflowRules.CanCheckIn(state));
    }

    [Theory]
    [InlineData("scheduled", false)]
    [InlineData("checked_in", true)]
    [InlineData("completed", false)]
    [InlineData("cancelled", false)]
    public void CompleteOnlyAfterArrival(string state, bool allowed)
    {
        Assert.Equal(allowed, AppointmentWorkflowRules.CanComplete(state));
    }

    [Theory]
    [InlineData("scheduled", true)]
    [InlineData("checked_in", false)]
    [InlineData("completed", false)]
    [InlineData("cancelled", false)]
    public void CancelOnlyBeforeArrival(string state, bool allowed)
    {
        Assert.Equal(allowed, AppointmentWorkflowRules.CanCancel(state));
    }
}
