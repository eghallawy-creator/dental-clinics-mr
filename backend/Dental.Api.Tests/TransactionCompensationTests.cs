using Dental.Api;
using Microsoft.AspNetCore.Http;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace Dental.Api.Tests;

public sealed class TransactionCompensationTests
{
    [Fact]
    public async Task AmbiguousCommitPreservesObjectsAndReleasesMemoryLeases()
    {
        var context = new DefaultHttpContext();
        var objectDeleted = false;
        var leaseReleased = false;
        TransactionCompensation.Register(context, _ =>
        {
            objectDeleted = true;
            return Task.CompletedTask;
        });
        TransactionCompensation.Register(context, _ =>
        {
            leaseReleased = true;
            return Task.CompletedTask;
        }, safeAfterAmbiguousCommit: true);
        await TransactionCompensation.RunAsync(context, NullLogger.Instance, commitOutcomeUnknown: true);
        Assert.False(objectDeleted);
        Assert.True(leaseReleased);
    }

    [Fact]
    public async Task CleanupRunsOnceInReverseOrderAndContinuesAfterFailure()
    {
        var context = new DefaultHttpContext();
        var calls = new List<int>();
        TransactionCompensation.Register(context, ct =>
        {
            Assert.False(ct.IsCancellationRequested);
            calls.Add(1);
            return Task.CompletedTask;
        });
        TransactionCompensation.Register(context, _ =>
        {
            calls.Add(2);
            throw new IOException("synthetic endpoint unavailable");
        });
        context.RequestAborted = new CancellationToken(canceled: true);
        await TransactionCompensation.RunAsync(context, NullLogger.Instance);
        await TransactionCompensation.RunAsync(context, NullLogger.Instance);
        Assert.Equal(new[] { 2, 1 }, calls);
    }
}
