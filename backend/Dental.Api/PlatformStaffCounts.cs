using System.Data;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Storage;

namespace Dental.Api;

public sealed record PlatformStaffCount(Guid ClinicId, long ActiveStaffCount);

/// <summary>
/// Reads only grouped active-account counts through a narrowly scoped database function.
/// Platform operators never receive cross-tenant Staff entities or credential fields.
/// </summary>
public static class PlatformStaffCounts
{
    public static async Task<IReadOnlyList<PlatformStaffCount>> GetAsync(
        DentalDb db, CancellationToken cancellationToken = default)
    {
        var connection = db.Database.GetDbConnection();
        var openedHere = connection.State != ConnectionState.Open;
        if (openedHere)
            await db.Database.OpenConnectionAsync(cancellationToken);

        try
        {
            await using var command = connection.CreateCommand();
            command.CommandText =
                "SELECT clinic_id, active_staff_count " +
                "FROM public.dental_platform_clinic_staff_counts()";
            command.Transaction = db.Database.CurrentTransaction?.GetDbTransaction();
            await using var reader = await command.ExecuteReaderAsync(cancellationToken);
            var counts = new List<PlatformStaffCount>();
            while (await reader.ReadAsync(cancellationToken))
                counts.Add(new PlatformStaffCount(reader.GetGuid(0), reader.GetInt64(1)));
            return counts;
        }
        finally
        {
            if (openedHere)
                await db.Database.CloseConnectionAsync();
        }
    }
}
