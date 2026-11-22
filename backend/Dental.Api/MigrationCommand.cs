using Finbuckle.MultiTenant.Abstractions;
using Finbuckle.MultiTenant.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;

namespace Dental.Api;

public static class MigrationCommand
{
    public static async Task<bool> TryRunAsync(string[] args, IConfiguration configuration)
    {
        var index = Array.IndexOf(args, "--migrate-db");
        if (index < 0) return false;

        var connection = configuration.GetConnectionString("Migrator");
        if (string.IsNullOrWhiteSpace(connection))
            throw new InvalidOperationException("Migration command requires ConnectionStrings__Migrator; runtime credentials are never a fallback.");
        var options = new DbContextOptionsBuilder<DentalDb>().UseNpgsql(connection).Options;
        var tenant = new TenantInfo { Id = "dental-schema-migrator", Identifier = "dental-schema-migrator" };
        await using var db = MultiTenantDbContext.Create<DentalDb, TenantInfo>(tenant, options);
        var known = db.Database.GetMigrations().ToArray();
        var applied = (await db.Database.GetAppliedMigrationsAsync()).ToArray();
        var target = index + 1 < args.Length && !args[index + 1].StartsWith("--", StringComparison.Ordinal)
            ? args[index + 1] : null;
        var targetIndex = target is null ? known.Length - 1 : target == "0" ? -1 :
            Array.FindIndex(known, name => name == target || name.EndsWith("_" + target, StringComparison.Ordinal));
        if (target is not null && target != "0" && targetIndex < 0)
            throw new InvalidOperationException("Unknown migration target.");
        if (applied.Any(name => !known.Contains(name, StringComparer.Ordinal)))
            throw new InvalidOperationException("Database contains migrations unknown to this binary; use its matching reviewed release.");
        if (applied.Any(name => Array.IndexOf(known, name) > targetIndex) &&
            !args.Contains("--allow-destructive-rollback", StringComparer.Ordinal))
            throw new InvalidOperationException("Rollback can remove schema, data and security policies. Rehearse a verified restore and pass --allow-destructive-rollback explicitly.");

        await db.GetService<IMigrator>().MigrateAsync(target);
        Console.WriteLine("Database migration command completed. Validate isolation and restore evidence before serving traffic.");
        return true;
    }
}
