using Finbuckle.MultiTenant.Abstractions;
using Finbuckle.MultiTenant.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Design;

namespace Dental.Api;

// No WebApplication startup, runtime credentials or patient data are needed to generate SQL.
public sealed class DesignTimeDentalDbFactory : IDesignTimeDbContextFactory<DentalDb>
{
    public DentalDb CreateDbContext(string[] args)
    {
        var connection = Environment.GetEnvironmentVariable("ConnectionStrings__Migrator")
            ?? throw new InvalidOperationException("Set ConnectionStrings__Migrator for EF migration commands.");
        var options = new DbContextOptionsBuilder<DentalDb>().UseNpgsql(connection).Options;
        var tenant = new TenantInfo { Id = "migration-schema", Identifier = "migration-schema" };
        return MultiTenantDbContext.Create<DentalDb, TenantInfo>(tenant, options);
    }
}
