using Dental.Api;
using Finbuckle.MultiTenant;
using Finbuckle.MultiTenant.Abstractions;
using Finbuckle.MultiTenant.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore;
using Xunit;

namespace Dental.Api.Tests;

public sealed class PlatformAdminTests
{
    private static DbContextOptions<DentalDb> NewOptions() =>
        new DbContextOptionsBuilder<DentalDb>()
            .UseInMemoryDatabase("platform-admin-" + Guid.NewGuid().ToString("N"))
            .Options;

    [Fact]
    public void LifecycleReasonMustBePresentAndBounded()
    {
        Assert.False(PlatformAdminEndpoints.ValidReason(null));
        Assert.False(PlatformAdminEndpoints.ValidReason("   "));
        Assert.False(PlatformAdminEndpoints.ValidReason("stop"));
        Assert.True(PlatformAdminEndpoints.ValidReason("Contract review"));
        Assert.False(PlatformAdminEndpoints.ValidReason(new string('x', 301)));
    }

    [Fact]
    public async Task PlatformTenantCanSeeDirectoryButNoClinicOwnedRows()
    {
        var options = NewOptions();
        var clinicId = Guid.NewGuid();
        var directoryTenant = new TenantInfo
        {
            Id = "dental-test-directory",
            Identifier = "dental-test-directory",
            Name = "Directory context"
        };
        var clinicTenant = new TenantInfo
        {
            Id = clinicId.ToString("D"),
            Identifier = clinicId.ToString("D"),
            Name = "Synthetic clinic"
        };
        var platformTenant = new TenantInfo
        {
            Id = Security.PlatformTenantId,
            Identifier = Security.PlatformTenantId,
            Name = "Platform control plane"
        };

        await using (var directory = MultiTenantDbContext.Create<DentalDb, TenantInfo>(directoryTenant, options))
        {
            directory.Clinics.Add(new Clinic { Id = clinicId, Name = "SYNTHETIC CLINIC A" });
            await directory.SaveChangesAsync();
        }
        await using (var clinic = MultiTenantDbContext.Create<DentalDb, TenantInfo>(clinicTenant, options))
        {
            clinic.Staff.Add(new StaffUser
            {
                ClinicId = clinicId,
                Name = "SYNTHETIC STAFF",
                EmailNormalized = "SYNTHETIC@EXAMPLE.INVALID",
                PasswordHash = "TEST-HASH",
                Role = Roles.Owner
            });
            await clinic.SaveChangesAsync();
        }

        await using var platform = MultiTenantDbContext.Create<DentalDb, TenantInfo>(platformTenant, options);
        Assert.Single(await platform.Clinics.AsNoTracking().ToListAsync());
        Assert.Empty(await platform.Staff.AsNoTracking().ToListAsync());
    }
}
