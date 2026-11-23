using Dental.Api;
using Finbuckle.MultiTenant.Abstractions;
using Finbuckle.MultiTenant.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore;
using Xunit;

namespace Dental.Api.Tests;

public sealed class FinbuckleTenantIsolationTests
{
    private static TenantInfo Tenant(Guid id) =>
        new() { Id = id.ToString("D"), Identifier = id.ToString("D") };

    private static DentalDb OpenTenant(DbContextOptions<DentalDb> options, Guid id) =>
        MultiTenantDbContext.Create<DentalDb, TenantInfo>(Tenant(id), options);

    private static TenantInfo DirectoryTenant() => new()
    {
        Id = "dental-test-directory",
        Identifier = "dental-test-directory",
        Name = "Synthetic test directory"
    };

    private static DbContextOptions<DentalDb> NewOptions() =>
        new DbContextOptionsBuilder<DentalDb>()
            .UseInMemoryDatabase("finbuckle-" + Guid.NewGuid().ToString("N"))
            .Options;

    [Fact]
    public void GlobalFiltersReturnOnlyTheCurrentClinicAndUnknownTenantSeesNoPatients()
    {
        var options = NewOptions();
        var clinicA = Guid.NewGuid();
        var clinicB = Guid.NewGuid();

        using (var a = OpenTenant(options, clinicA))
        {
            a.Clinics.Add(new Clinic { Id = clinicA, Name = "Synthetic A" });
            a.Patients.Add(new Patient {
                ClinicId = clinicA, OperationId = Guid.NewGuid(), Name = "FAKE-A"
            });
            a.SaveChanges();
        }

        using (var b = OpenTenant(options, clinicB))
        {
            b.Clinics.Add(new Clinic { Id = clinicB, Name = "Synthetic B" });
            b.Patients.Add(new Patient {
                ClinicId = clinicB, OperationId = Guid.NewGuid(), Name = "FAKE-B"
            });
            b.SaveChanges();
        }

        using (var aRead = OpenTenant(options, clinicA))
        {
            var patients = aRead.Patients.AsNoTracking().ToList();
            Assert.Single(patients);
            Assert.Equal("FAKE-A", patients[0].Name);
            Assert.Equal(clinicA.ToString("D"), patients[0].TenantId);
        }

        using (var bRead = OpenTenant(options, clinicB))
        {
            var patients = bRead.Patients.AsNoTracking().ToList();
            Assert.Single(patients);
            Assert.Equal("FAKE-B", patients[0].Name);
            Assert.Equal(clinicB.ToString("D"), patients[0].TenantId);
        }

        // A valid but unknown tenant sees no clinic-owned records. Clinic is
        // the shared directory root and is intentionally not tenant-filtered.
        using (var unknown = OpenTenant(options, Guid.NewGuid()))
        {
            Assert.Empty(unknown.Patients.AsNoTracking().ToList());
            Assert.Equal(2, unknown.Clinics.AsNoTracking().Count());
        }
    }

    [Fact]
    public void TrackingStampsTenantIdAndRejectsCrossClinicWrites()
    {
        var options = NewOptions();
        var clinicA = Guid.NewGuid();
        var clinicB = Guid.NewGuid();

        using (var a = OpenTenant(options, clinicA))
        {
            var patient = new Patient {
                OperationId = Guid.NewGuid(), Name = "FAKE-AUTO-STAMP"
            };
            a.Patients.Add(patient);
            a.SaveChanges();
            Assert.Equal(clinicA.ToString("D"), patient.TenantId);
        }

        using (var a = OpenTenant(options, clinicA))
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
        using (var seed = MultiTenantDbContext.Create<DentalDb,TenantInfo>(DirectoryTenant(), options))
        {
            seed.Clinics.Add(new Clinic { Id = existingId, Name = "Synthetic Store Tenant" });
            await seed.SaveChangesAsync();
        }

        var store = new ClinicTenantStore(options);
        var found = await store.GetByIdentifierAsync(existingId.ToString("D"));
        Assert.NotNull(found);
        Assert.Equal(existingId.ToString("D"), found.Id);

        var missing = await store.GetByIdentifierAsync(Guid.NewGuid().ToString("D"));
        Assert.Null(missing);
        Assert.Null(await store.GetByIdentifierAsync("not-a-guid"));
    }

    [Fact]
    public void ClinicalFileMetadataIsFilteredByClinicTenant()
    {
        var options = NewOptions();
        var clinicA = Guid.NewGuid();
        var clinicB = Guid.NewGuid();

        using (var a = OpenTenant(options, clinicA))
        {
            a.ClinicalFiles.Add(new ClinicalFile
            {
                ClinicId = clinicA,
                PatientId = Guid.NewGuid(),
                AuthorId = Guid.NewGuid(),
                OperationId = Guid.NewGuid(),
                MediaType = "application/pdf",
                ByteLength = 128,
                Sha256Hex = new string('a', 64),
                State = "quarantined"
            });
            a.SaveChanges();
        }

        using (var aRead = OpenTenant(options, clinicA))
            Assert.Single(aRead.ClinicalFiles.AsNoTracking().ToList());

        using (var bRead = OpenTenant(options, clinicB))
            Assert.Empty(bRead.ClinicalFiles.AsNoTracking().ToList());
    }

}
