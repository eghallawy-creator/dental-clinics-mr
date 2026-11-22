using Dental.Api;
using Xunit;

namespace Dental.Api.Tests;

public sealed class TreatmentBillingRulesTests
{
    [Fact]
    public void RequestRequiresUniqueNonEmptyOperationAndOneToTwentyFiveItemIds()
    {
        var operation = Guid.NewGuid();
        var first = Guid.NewGuid();
        var second = Guid.NewGuid();

        Assert.True(TreatmentBillingRules.ValidRequest(operation, new[] { first }));
        Assert.True(TreatmentBillingRules.ValidRequest(operation, new[] { first, second }));
        Assert.False(TreatmentBillingRules.ValidRequest(Guid.Empty, new[] { first }));
        Assert.False(TreatmentBillingRules.ValidRequest(operation, null));
        Assert.False(TreatmentBillingRules.ValidRequest(operation, Array.Empty<Guid>()));
        Assert.False(TreatmentBillingRules.ValidRequest(operation, new[] { first, first }));
        Assert.False(TreatmentBillingRules.ValidRequest(operation, new[] { Guid.Empty }));
        Assert.False(TreatmentBillingRules.ValidRequest(operation,
            Enumerable.Range(0, 26).Select(_ => Guid.NewGuid()).ToArray()));
    }

    [Theory]
    [InlineData("planned", false)]
    [InlineData("accepted", false)]
    [InlineData("in_progress", false)]
    [InlineData("completed", true)]
    [InlineData("cancelled", false)]
    public void OnlyCompletedUnbilledItemsAreBillable(string status, bool expected)
    {
        var item = new TreatmentPlanItem { Status = status };
        Assert.Equal(expected, TreatmentBillingRules.IsBillable(item));
    }

    [Fact]
    public void InvoicedOrTimestampedItemsCannotBeBilledAgain()
    {
        var invoiceId = Guid.NewGuid();
        Assert.False(TreatmentBillingRules.IsBillable(new TreatmentPlanItem
        {
            Status = "completed",
            InvoiceId = invoiceId
        }));
        Assert.False(TreatmentBillingRules.IsBillable(new TreatmentPlanItem
        {
            Status = "completed",
            BilledAt = DateTimeOffset.UtcNow
        }));
    }
}
