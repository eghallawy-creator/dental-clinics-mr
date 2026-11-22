using System.Data;
using System.Data.Common;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Storage;

namespace Dental.Api;

/// <summary>
/// The only global authentication lookups. PostgreSQL functions expose one matching
/// identity row and only the columns required to verify its password and issue a token.
/// They are owned by a NOLOGIN BYPASSRLS role; the API role has EXECUTE, not table-wide
/// cross-tenant SELECT privileges.
/// </summary>
public sealed record StaffLoginResult(StaffUser User, string ClinicStatus);

public static class LoginLookup
{
    public static Task<StaffLoginResult?> FindStaffAsync(
        DentalDb db, string normalizedEmail, CancellationToken cancellationToken = default) =>
        ReadOneAsync(db,
            "SELECT \"Id\", \"ClinicId\", \"EmailNormalized\", \"PasswordHash\", \"Role\", \"Active\", \"ClinicStatus\" " +
            "FROM public.dental_lookup_staff_for_login(@p_email)",
            normalizedEmail,
            reader => new StaffLoginResult(
                new StaffUser
                {
                    Id = reader.GetGuid(0),
                    ClinicId = reader.GetGuid(1),
                    EmailNormalized = reader.GetString(2),
                    PasswordHash = reader.GetString(3),
                    Role = reader.GetString(4),
                    Active = reader.GetBoolean(5)
                },
                reader.GetString(6)),
            cancellationToken);

    public static Task<PlatformAdmin?> FindPlatformAdminAsync(
        DentalDb db, string normalizedEmail, CancellationToken cancellationToken = default) =>
        ReadOneAsync(db,
            "SELECT \"Id\", \"DisplayName\", \"EmailNormalized\", \"PasswordHash\", \"Active\" " +
            "FROM public.dental_lookup_platform_admin_for_login(@p_email)",
            normalizedEmail,
            reader => new PlatformAdmin
            {
                Id = reader.GetGuid(0),
                DisplayName = reader.GetString(1),
                EmailNormalized = reader.GetString(2),
                PasswordHash = reader.GetString(3),
                Active = reader.GetBoolean(4)
            },
            cancellationToken);

    /// <summary>
    /// Checks a single normalized email through a narrow platform-context-only function.
    /// It does not return staff identity or credential material.
    /// </summary>
    public static async Task<bool> StaffEmailExistsAsync(
        DentalDb db, string normalizedEmail, CancellationToken cancellationToken = default)
    {
        var connection = db.Database.GetDbConnection();
        var openedHere = connection.State != ConnectionState.Open;
        if (openedHere)
            await db.Database.OpenConnectionAsync(cancellationToken);

        try
        {
            await using var command = connection.CreateCommand();
            command.CommandText = "SELECT public.dental_staff_email_exists(@p_email)";
            command.Transaction = db.Database.CurrentTransaction?.GetDbTransaction();
            var parameter = command.CreateParameter();
            parameter.ParameterName = "p_email";
            parameter.Value = normalizedEmail;
            command.Parameters.Add(parameter);
            var result = await command.ExecuteScalarAsync(cancellationToken);
            return result is bool exists && exists;
        }
        finally
        {
            if (openedHere)
                await db.Database.CloseConnectionAsync();
        }
    }

    private static async Task<T?> ReadOneAsync<T>(
        DentalDb db,
        string sql,
        string normalizedEmail,
        Func<DbDataReader, T> map,
        CancellationToken cancellationToken) where T : class
    {
        var connection = db.Database.GetDbConnection();
        var openedHere = connection.State != ConnectionState.Open;
        if (openedHere)
            await db.Database.OpenConnectionAsync(cancellationToken);

        try
        {
            await using var command = connection.CreateCommand();
            command.CommandText = sql;
            command.Transaction = db.Database.CurrentTransaction?.GetDbTransaction();
            var parameter = command.CreateParameter();
            parameter.ParameterName = "p_email";
            parameter.Value = normalizedEmail;
            command.Parameters.Add(parameter);

            await using var reader = await command.ExecuteReaderAsync(cancellationToken);
            return await reader.ReadAsync(cancellationToken) ? map(reader) : null;
        }
        finally
        {
            if (openedHere)
                await db.Database.CloseConnectionAsync();
        }
    }
}
