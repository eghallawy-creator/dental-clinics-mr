using Dental.Api;
using Finbuckle.MultiTenant.Abstractions;
using Finbuckle.MultiTenant.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore;
using Testcontainers.PostgreSql;
using Xunit;

namespace Dental.Api.Tests;

/// <summary>
/// Uses an actual disposable PostgreSQL 17 server for Finbuckle/EF integration.
/// It complements (does not replace) scripts/smoke_rls.py, which exercises
/// the deployed FORCE RLS policies under the restricted dental_app login.
/// </summary>
public sealed class PostgreSqlTenantContainerTests
{
    private static TenantInfo Tenant(Guid clinicId) => new()
    {
        Id = clinicId.ToString("D"),
        Identifier = clinicId.ToString("D"),
        Name = "Synthetic clinic"
    };

    private static DentalDb OpenTenant(DbContextOptions<DentalDb> options, Guid clinicId) =>
        MultiTenantDbContext.Create<DentalDb, TenantInfo>(Tenant(clinicId), options);

    [Fact]
    [Trait("Category", "Docker")]
    public async Task PostgreSqlPersistsOnlyOwnClinicPatientsAndRejectsForeignWrites()
    {
        // No real medical records or external database credentials.
        // A pre-created, empty synthetic database allows the same PostgreSQL
        // integration assertions on machines without a container runtime.
        var nativeConnection = Environment.GetEnvironmentVariable("DENTAL_TEST_POSTGRES_CONNECTION");
        if (!string.IsNullOrWhiteSpace(nativeConnection) &&
            !new Npgsql.NpgsqlConnectionStringBuilder(nativeConnection).Database.StartsWith("dental_test_", StringComparison.Ordinal))
            throw new InvalidOperationException("Native test database name must start with dental_test_.");
        await using var postgres = string.IsNullOrWhiteSpace(nativeConnection)
            ? new PostgreSqlBuilder("postgres:17").Build() : null;
        if (postgres is not null) await postgres.StartAsync();

        var options = new DbContextOptionsBuilder<DentalDb>()
            .UseNpgsql(nativeConnection ?? postgres!.GetConnectionString())
            .Options;

        var clinicA = Guid.NewGuid();
        var clinicB = Guid.NewGuid();
        var unknownClinic = Guid.NewGuid();
        var patientAId = Guid.NewGuid();
        var patientBId = Guid.NewGuid();

        await using (var schema = OpenTenant(options, clinicA))
        {
            await schema.Database.EnsureCreatedAsync();
        }

        await using (var a = OpenTenant(options, clinicA))
        {
            a.Clinics.Add(new Clinic { Id = clinicA, Name = "SYNTHETIC A" });
            a.Patients.Add(new Patient
            {
                Id = patientAId,
                ClinicId = clinicA,
                OperationId = Guid.NewGuid(),
                Name = "SYNTHETIC PATIENT A"
            });
            await a.SaveChangesAsync();
        }

        await using (var b = OpenTenant(options, clinicB))
        {
            b.Clinics.Add(new Clinic { Id = clinicB, Name = "SYNTHETIC B" });
            b.Patients.Add(new Patient
            {
                Id = patientBId,
                ClinicId = clinicB,
                OperationId = Guid.NewGuid(),
                Name = "SYNTHETIC PATIENT B"
            });
            await b.SaveChangesAsync();
        }

        await using (var a = OpenTenant(options, clinicA))
        {
            var patients = await a.Patients.AsNoTracking().ToListAsync();
            Assert.Single(patients);
            Assert.Equal(patientAId, patients[0].Id);
            Assert.Equal(clinicA.ToString("D"), patients[0].TenantId);
            Assert.DoesNotContain(patients, p => p.Id == patientBId);
        }

        await using (var b = OpenTenant(options, clinicB))
        {
            var patients = await b.Patients.AsNoTracking().ToListAsync();
            Assert.Single(patients);
            Assert.Equal(patientBId, patients[0].Id);
            Assert.Equal(clinicB.ToString("D"), patients[0].TenantId);
        }

        await using (var unknown = OpenTenant(options, unknownClinic))
        {
            Assert.Empty(await unknown.Patients.AsNoTracking().ToListAsync());
        }

        await using (var a = OpenTenant(options, clinicA))
        {
            Assert.Throws<MultiTenantException>(() =>
            {
                a.Patients.Add(new Patient
                {
                    ClinicId = clinicB,
                    OperationId = Guid.NewGuid(),
                    Name = "SYNTHETIC FORGED PATIENT"
                });
                a.SaveChanges();
            });
        }
    }
}
