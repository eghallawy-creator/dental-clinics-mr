using System.Data.Common;
using Microsoft.EntityFrameworkCore.Diagnostics;

namespace Dental.Api;

/// <summary>
/// Fails closed when an EF Core command bypasses the request/unit-of-work transaction.
/// Tenant RLS depends on SET LOCAL being applied inside that same transaction.
/// The clinic directory store opens its own narrowly scoped transaction.
/// </summary>
public sealed class TenantCommandGuardInterceptor : DbCommandInterceptor
{
    private static void EnsureTransaction(DbCommand command)
    {
        if (command.Transaction is null)
        {
            throw new InvalidOperationException(
                "A DentalDb command ran outside a transaction. Tenant-scoped PostgreSQL access requires " +
                "the ClinicRlsTransactionFilter (or an explicit tenant transaction) so app.clinic_id " +
                "and app.actor_role are transaction-local.");
        }
    }

    public override InterceptionResult<DbDataReader> ReaderExecuting(
        DbCommand command, CommandEventData eventData, InterceptionResult<DbDataReader> result)
    {
        EnsureTransaction(command);
        return result;
    }

    public override ValueTask<InterceptionResult<DbDataReader>> ReaderExecutingAsync(
        DbCommand command, CommandEventData eventData, InterceptionResult<DbDataReader> result,
        CancellationToken cancellationToken = default)
    {
        EnsureTransaction(command);
        return ValueTask.FromResult(result);
    }

    public override InterceptionResult<int> NonQueryExecuting(
        DbCommand command, CommandEventData eventData, InterceptionResult<int> result)
    {
        EnsureTransaction(command);
        return result;
    }

    public override ValueTask<InterceptionResult<int>> NonQueryExecutingAsync(
        DbCommand command, CommandEventData eventData, InterceptionResult<int> result,
        CancellationToken cancellationToken = default)
    {
        EnsureTransaction(command);
        return ValueTask.FromResult(result);
    }

    public override InterceptionResult<object> ScalarExecuting(
        DbCommand command, CommandEventData eventData, InterceptionResult<object> result)
    {
        EnsureTransaction(command);
        return result;
    }

    public override ValueTask<InterceptionResult<object>> ScalarExecutingAsync(
        DbCommand command, CommandEventData eventData, InterceptionResult<object> result,
        CancellationToken cancellationToken = default)
    {
        EnsureTransaction(command);
        return ValueTask.FromResult(result);
    }
}
