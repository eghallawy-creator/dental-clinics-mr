using Dental.Api;
using Finbuckle.MultiTenant.Abstractions;
using Finbuckle.MultiTenant.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using Xunit;

namespace Dental.Api.Tests;

public sealed class FinbuckleTenantIsolationTests
{
    private static TenantInfo Tenant(Guid id) =>
        new() { Id = id.ToString("D"), Identifier = id.ToString("D") };

    private static DentalDb OpenTenant(DbContextOptions<DentalDb> options, Guid id) =>
        MultiTenantDbContext.Create<DentalDb, TenantInfo>(Tenant(id), options);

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
    public void CompositeKeysRequireAnExplicitTenantAndRejectCrossClinicWrites()
    {
        var options = NewOptions();
        var clinicA = Guid.NewGuid();
        var clinicB = Guid.NewGuid();

        using (var a = OpenTenant(options, clinicA))
        {
            var patient = new Patient {
                ClinicId = clinicA, OperationId = Guid.NewGuid(), Name = "FAKE-EXPLICIT-TENANT"
            };
            a.Patients.Add(patient);
            a.SaveChanges();
            Assert.Equal(clinicA.ToString("D"), patient.TenantId);
        }

        // A tenant is part of the database identity. New rows must declare it before
        // EF attaches them; omitting it fails closed before any SQL is generated.
        using (var missing = OpenTenant(options, clinicA))
            Assert.Throws<InvalidOperationException>(() => missing.Patients.Add(new Patient {
                OperationId = Guid.NewGuid(), Name = "FAKE-MISSING-TENANT"
            }));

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
    public async Task ClinicTenantStoreRejectsMalformedIdentifiersAndResolvesReservedPlatformTenant()
    {
        // The InMemory provider cannot execute PostgreSQL SET LOCAL or transactions.
        // Existing-clinic resolution is exercised by the PostgreSQL-backed API smoke
        // workflow, which logs into two real synthetic clinic tenants.
        var store = new ClinicTenantStore(
            NewOptions(),
            new ConfigurationBuilder().AddInMemoryCollection(
                new Dictionary<string, string?>
                {
                    ["DENTAL_RLS_HMAC_KEY"] = new string('a', 64)
                }).Build());

        Assert.Null(await store.GetByIdentifierAsync("not-a-guid"));
        var platform = await store.GetByIdentifierAsync(Security.PlatformTenantId);
        Assert.NotNull(platform);
        Assert.Equal(Security.PlatformTenantId, platform.Id);
        Assert.Equal(Security.PlatformTenantId, platform.Identifier);
    }
}
