namespace Dental.Api;

/// <summary>Best-effort cleanup for external writes whose database transaction rolls back.</summary>
public static class TransactionCompensation
{
    private static readonly object ItemKey = new();
    private sealed record Cleanup(Func<CancellationToken, Task> Run, bool SafeAfterAmbiguousCommit);

    public static void Register(HttpContext context, Func<CancellationToken, Task> compensation,
        bool safeAfterAmbiguousCommit = false)
    {
        if (!context.Items.TryGetValue(ItemKey, out var value) ||
            value is not List<Cleanup> actions)
        {
            actions = [];
            context.Items[ItemKey] = actions;
        }
        actions.Add(new Cleanup(compensation, safeAfterAmbiguousCommit));
    }

    public static async Task RunAsync(HttpContext context, ILogger logger,
        bool commitOutcomeUnknown = false)
    {
        if (!context.Items.TryGetValue(ItemKey, out var value) ||
            value is not List<Cleanup> actions)
            return;
        context.Items.Remove(ItemKey);
        for (var i = actions.Count - 1; i >= 0; i--)
        {
            // A lost COMMIT response can still mean the metadata was committed.
            // Never delete the corresponding object until a durable reconciler
            // can check the metadata from a fresh transaction.
            if (commitOutcomeUnknown && !actions[i].SafeAfterAmbiguousCommit)
            {
                logger.LogCritical("Database commit outcome is unknown; object reconciliation is required before cleanup.");
                continue;
            }
            // Do not inherit a disconnected upload's cancelled request token.
            // Bound cleanup separately so a failed object endpoint cannot hang the API.
            using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(15));
            try { await actions[i].Run(deadline.Token).WaitAsync(deadline.Token); }
            catch (Exception exception)
            {
                logger.LogError(exception,
                    "A transaction compensation action failed; object reconciliation is required.");
            }
        }
    }
}
