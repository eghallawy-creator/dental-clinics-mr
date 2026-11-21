using Dental.Api;
using Finbuckle.MultiTenant.Abstractions;
using Microsoft.EntityFrameworkCore;
using Xunit;

namespace Dental.Api.Tests;

public sealed class FinbuckleTenantIsolationTests
{
    private static TenantInfo<Guid> Tenant(Guid id) =>
        new() { Id = id, Identifier = id.ToString("D") };

    private static DbContextOptions<DentalDb> NewOptions() =>
        new DbContextOptionsBuilder<DentalDb>()
            .UseInMemoryDatabase("finbuckle-" + Guid.NewGuid().ToString("N"))
            .Options;

    [Fact]
    public void GlobalFiltersReturnOnlyTheCurrentClinicAndFailClosedWithoutTenant()
    {
        var options = NewOptions();
        var clinicA = Guid.NewGuid();
        var clinicB = Guid.NewGuid();

        using (var a = new DentalDb(options) { TenantInfo = Tenant(clinicA) })
        {
            a.Clinics.Add(new Clinic { Id = clinicA, Name = "Synthetic A" });
            a.Patients.Add(new Patient {
                ClinicId = clinicA, OperationId = Guid.NewGuid(), Name = "FAKE-A"
            });
            a.SaveChanges();
        }

        using (var b = new DentalDb(options) { TenantInfo = Tenant(clinicB) })
        {
            b.Clinics.Add(new Clinic { Id = clinicB, Name = "Synthetic B" });
            b.Patients.Add(new Patient {
                ClinicId = clinicB, OperationId = Guid.NewGuid(), Name = "FAKE-B"
            });
            b.SaveChanges();
        }

        using (var aRead = new DentalDb(options) { TenantInfo = Tenant(clinicA) })
        {
            var patients = aRead.Patients.AsNoTracking().ToList();
            Assert.Single(patients);
            Assert.Equal("FAKE-A", patients[0].Name);
            Assert.Equal(clinicA, patients[0].TenantId);
        }

        using (var bRead = new DentalDb(options) { TenantInfo = Tenant(clinicB) })
        {
            var patients = bRead.Patients.AsNoTracking().ToList();
            Assert.Single(patients);
            Assert.Equal("FAKE-B", patients[0].Name);
            Assert.Equal(clinicB, patients[0].TenantId);
        }

        // No tenant must never mean "all tenants". Clinic is only the directory root.
        using (var unresolved = new DentalDb(options))
        {
            Assert.Empty(unresolved.Patients.AsNoTracking().ToList());
            Assert.Equal(2, unresolved.Clinics.AsNoTracking().Count());
        }
    }

    [Fact]
    public void TrackingStampsTenantIdAndRejectsCrossClinicWrites()
    {
        var options = NewOptions();
        var clinicA = Guid.NewGuid();
        var clinicB = Guid.NewGuid();

        using (var a = new DentalDb(options) { TenantInfo = Tenant(clinicA) })
        {
            var patient = new Patient {
                OperationId = Guid.NewGuid(), Name = "FAKE-AUTO-STAMP"
            };
            a.Patients.Add(patient);
            a.SaveChanges();
            Assert.Equal(clinicA, patient.TenantId);
        }

        using (var a = new DentalDb(options) { TenantInfo = Tenant(clinicA) })
        {
            var foreign = new Patient {
                ClinicId = clinicB, OperationId = Guid.NewGuid(), Name = "FAKE-FOREIGN"
            };
            var error = Record.Exception(() =>
            {
                a.Patients.Add(foreign);
                a.SaveChanges();
            });
            Assert.IsType<MultiTenantException>(error);
        }
    }

    [Fact]
    public async Task ClinicTenantStoreResolvesOnlyExistingDirectoryRows()
    {
        var options = NewOptions();
        var existingId = Guid.NewGuid();
        using (var seed = new DentalDb(options))
        {
            seed.Clinics.Add(new Clinic { Id = existingId, Name = "Synthetic Store Tenant" });
            await seed.SaveChangesAsync();
        }

        var store = new ClinicTenantStore(options);
        var found = await store.GetByIdentifierAsync(existingId.ToString("D"));
        Assert.NotNull(found);
        Assert.Equal(existingId, found.Id);

        var missing = await store.GetByIdentifierAsync(Guid.NewGuid().ToString("D"));
        Assert.Null(missing);
        Assert.Null(await store.GetByIdentifierAsync("not-a-guid"));
    }
}
