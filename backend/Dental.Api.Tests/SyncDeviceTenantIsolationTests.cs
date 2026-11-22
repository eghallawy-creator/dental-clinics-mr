using Dental.Api;
using Finbuckle.MultiTenant;
using Finbuckle.MultiTenant.Abstractions;
using Finbuckle.MultiTenant.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore;
using Xunit;

namespace Dental.Api.Tests;

public sealed class SyncDeviceTenantIsolationTests
{
    private static TenantInfo Tenant(Guid id) => new()
    {
        Id = id.ToString("D"),
        Identifier = id.ToString("D"),
        Name = "Synthetic test tenant"
    };

    [Fact]
    public async Task DeviceRegistryQueriesAreScopedToTheCurrentClinic()
    {
        var options = new DbContextOptionsBuilder<DentalDb>()
            .UseInMemoryDatabase("sync-devices-" + Guid.NewGuid().ToString("N"))
            .Options;
        var clinicA = Guid.NewGuid();
        var clinicB = Guid.NewGuid();

        await using (var a = MultiTenantDbContext.Create<DentalDb, TenantInfo>(Tenant(clinicA), options))
        {
            a.SyncDevices.Add(new SyncDevice
            {
                Id = Guid.NewGuid(),
                ClinicId = clinicA,
                StaffId = Guid.NewGuid(),
                DeviceName = "FAKE-A"
            });
            await a.SaveChangesAsync();
        }

        await using (var b = MultiTenantDbContext.Create<DentalDb, TenantInfo>(Tenant(clinicB), options))
        {
            b.SyncDevices.Add(new SyncDevice
            {
                Id = Guid.NewGuid(),
                ClinicId = clinicB,
                StaffId = Guid.NewGuid(),
                DeviceName = "FAKE-B"
            });
            await b.SaveChangesAsync();
        }

        await using var readA = MultiTenantDbContext.Create<DentalDb, TenantInfo>(Tenant(clinicA), options);
        await using var readB = MultiTenantDbContext.Create<DentalDb, TenantInfo>(Tenant(clinicB), options);
        Assert.Equal("FAKE-A", Assert.Single(await readA.SyncDevices.AsNoTracking().ToListAsync()).DeviceName);
        Assert.Equal("FAKE-B", Assert.Single(await readB.SyncDevices.AsNoTracking().ToListAsync()).DeviceName);
    }


    [Fact]
    public async Task ForeignClinicDeviceIdIsNotVisibleToAnotherClinic()
    {
        var options = new DbContextOptionsBuilder<DentalDb>()
            .UseInMemoryDatabase("sync-device-read-" + Guid.NewGuid().ToString("N"))
            .Options;
        var clinicA = Guid.NewGuid();
        var clinicB = Guid.NewGuid();
        var foreignDeviceId = Guid.NewGuid();

        await using (var b = MultiTenantDbContext.Create<DentalDb, TenantInfo>(Tenant(clinicB), options))
        {
            b.SyncDevices.Add(new SyncDevice
            {
                Id = foreignDeviceId,
                ClinicId = clinicB,
                StaffId = Guid.NewGuid(),
                DeviceName = "FAKE-FOREIGN"
            });
            await b.SaveChangesAsync();
        }

        await using var a = MultiTenantDbContext.Create<DentalDb, TenantInfo>(Tenant(clinicA), options);
        var foreign = await a.SyncDevices.AsNoTracking()
            .FirstOrDefaultAsync(x => x.Id == foreignDeviceId && x.TenantId == clinicA.ToString("D"));

        Assert.Null(foreign);
    }

    [Fact]
    public async Task TenantCannotRegisterDeviceForAnotherClinic()
    {
        var options = new DbContextOptionsBuilder<DentalDb>()
            .UseInMemoryDatabase("sync-device-write-" + Guid.NewGuid().ToString("N"))
            .Options;
        var clinicA = Guid.NewGuid();
        var clinicB = Guid.NewGuid();
        await using var db = MultiTenantDbContext.Create<DentalDb, TenantInfo>(Tenant(clinicA), options);
        db.SyncDevices.Add(new SyncDevice
        {
            Id = Guid.NewGuid(),
            ClinicId = clinicB,
            StaffId = Guid.NewGuid(),
            DeviceName = "FAKE-FOREIGN"
        });
        await Assert.ThrowsAsync<MultiTenantException>(() => db.SaveChangesAsync());
    }
}
