using System.Data;
using System.Security.Claims;
using Microsoft.AspNetCore.Http;
using Microsoft.EntityFrameworkCore;

namespace Dental.Api;

public static class TransactionCompensation
{
    private static readonly object ItemKey = new();

    public static void Register(HttpContext context, Func<CancellationToken, Task> compensation)
    {
        if (!context.Items.TryGetValue(ItemKey, out var value) ||
            value is not List<Func<CancellationToken, Task>> actions)
        {
            actions = [];
            context.Items[ItemKey] = actions;
        }
        actions.Add(compensation);
    }

    public static async Task RunAsync(HttpContext context, ILogger logger)
    {
        if (!context.Items.TryGetValue(ItemKey, out var value) ||
            value is not List<Func<CancellationToken, Task>> actions)
            return;

        context.Items.Remove(ItemKey);
        for (var i = actions.Count - 1; i >= 0; i--)
        {
            try { await actions[i](CancellationToken.None); }
            catch (Exception exception)
            {
                logger.LogError(exception, "A transaction compensation action failed; reconciliation is required.");
            }
        }
    }
}
/// <summary>Endpoint metadata for the few operations that require SERIALIZABLE isolation.</summary>
public sealed record TenantTransactionMetadata(IsolationLevel IsolationLevel);

/// <summary>
/// Wraps every authenticated API handler in one database transaction and sets the
/// PostgreSQL RLS context with SET LOCAL. The transaction commits before the IResult
/// is executed, so a serialization failure cannot be reported as a successful write.
/// </summary>
public sealed class ClinicRlsTransactionFilter : IEndpointFilter
{
    public async ValueTask<object?> InvokeAsync(
        EndpointFilterInvocationContext context,
        EndpointFilterDelegate next)
    {
        var http = context.HttpContext;
        var principal = http.User;

        // Both login endpoints use tightly scoped SECURITY DEFINER lookup functions;
        // they run before an authenticated tenant context exists.
        if (principal.Identity?.IsAuthenticated != true ||
            http.Request.Path.Equals("/api/v1/auth/login", StringComparison.OrdinalIgnoreCase) ||
            http.Request.Path.Equals("/api/v1/platform/auth/login", StringComparison.OrdinalIgnoreCase))
        {
            return await next(context);
        }

        if (!Guid.TryParse(principal.FindFirst("clinic_id")?.Value, out var clinicId) ||
            !Guid.TryParse(principal.FindFirst("sub")?.Value, out var actorId) ||
            actorId == Guid.Empty)
        {
            return Results.Unauthorized();
        }

        var role = principal.FindFirst(ClaimTypes.Role)?.Value;
        if (string.IsNullOrWhiteSpace(role))
            return Results.Unauthorized();

        var isPlatformAdmin = string.Equals(role, Roles.PlatformAdmin, StringComparison.Ordinal);
        if (isPlatformAdmin)
        {
            if (clinicId.ToString("D") != Security.PlatformTenantId ||
                principal.FindFirst("scope")?.Value != "platform")
                return Results.Unauthorized();
        }
        else if (clinicId == Guid.Empty || clinicId.ToString("D") == Security.PlatformTenantId)
        {
            return Results.Unauthorized();
        }

        var db = http.RequestServices.GetRequiredService<DentalDb>();
        var metadata = http.GetEndpoint()?.Metadata.GetMetadata<TenantTransactionMetadata>();
        var isolation = metadata?.IsolationLevel ?? IsolationLevel.ReadCommitted;
        var cancellationToken = http.RequestAborted;

        await using var transaction = await db.Database.BeginTransactionAsync(isolation, cancellationToken);
        var commitAttempted = false;
        try
        {
            // true means transaction-local. The value disappears on commit/rollback,
            // including when Npgsql or PgBouncer reuses the physical connection.
            await db.Database.ExecuteSqlInterpolatedAsync(
                $"SELECT set_config('app.clinic_id', {clinicId.ToString("D")}, true)",
                cancellationToken);
            await db.Database.ExecuteSqlInterpolatedAsync(
                $"SELECT set_config('app.actor_role', {role}, true)",
                cancellationToken);
            var signature = RlsTenantContext.CreateSignature(clinicId, role,
                http.RequestServices.GetRequiredService<IConfiguration>());
            await db.Database.ExecuteSqlInterpolatedAsync(
                $"SELECT set_config('app.clinic_signature', {signature}, true)",
                cancellationToken);

            if (isPlatformAdmin)
            {
                var active = await db.PlatformAdmins.AsNoTracking()
                    .AnyAsync(x => x.Id == actorId && x.Active, cancellationToken);
                if (!active)
                    return Results.Unauthorized();
            }
            else
            {
                var active = await db.Staff.AsNoTracking().AnyAsync(x =>
                    x.Id == actorId &&
                    x.TenantId == clinicId.ToString("D") &&
                    x.Active &&
                    x.Role == role, cancellationToken);
                if (!active)
                    return Results.Unauthorized();

                var clinicActive = await db.Clinics.AsNoTracking().AnyAsync(x =>
                    x.Id == clinicId && x.Status == ClinicStatuses.Active, cancellationToken);
                if (!clinicActive)
                    return Results.Forbid();
            }

            var result = await next(context);
            if (result is IStatusCodeHttpResult { StatusCode: >= 400 })
            {
                await TransactionCompensation.RunAsync(http,
                    http.RequestServices.GetRequiredService<ILogger<ClinicRlsTransactionFilter>>());
                return result; // Dispose rolls the transaction back.
            }

            commitAttempted = true;
            await transaction.CommitAsync(cancellationToken);
            return result;
        }
        catch (Exception exception) when (BookingConcurrency.IsRetryable(exception))
        {
            // PostgreSQL may already have aborted/completed the transaction for SQLSTATE 40001.
            // Remove any uploaded object whose metadata transaction did not commit.
            await TransactionCompensation.RunAsync(http,
                http.RequestServices.GetRequiredService<ILogger<ClinicRlsTransactionFilter>>());
            return Results.Conflict(new { error = "concurrent_transaction_retry" });
        }
        catch (Exception exception)
        {
            if (!commitAttempted)
            {
                // Before CommitAsync, the metadata transaction is definitely uncommitted.
                await TransactionCompensation.RunAsync(http,
                    http.RequestServices.GetRequiredService<ILogger<ClinicRlsTransactionFilter>>());
            }
            else
            {
                // A lost commit acknowledgement is ambiguous. Deleting the object could
                // leave a committed MedicalFiles row pointing at missing bytes.
                http.RequestServices.GetRequiredService<ILogger<ClinicRlsTransactionFilter>>()
                    .LogError(exception, "Database commit outcome is uncertain; medical object retained for orphan reconciliation.");
            }
            throw;
        }
    }
}
