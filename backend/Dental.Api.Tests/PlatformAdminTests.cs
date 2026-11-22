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
    public void PlanAndClinicProvisioningInputsAreValidated()
    {
        Assert.True(PlatformAdminEndpoints.ValidPlanCode("starter"));
        Assert.True(PlatformAdminEndpoints.ValidPlanCode("clinic-pro"));
        Assert.True(PlatformAdminEndpoints.ValidPlanCode("clinic-pro-2"));
        Assert.False(PlatformAdminEndpoints.ValidPlanCode("Starter"));
        Assert.False(PlatformAdminEndpoints.ValidPlanCode("x"));
        Assert.False(PlatformAdminEndpoints.ValidPlanCode("starter plan"));
        Assert.False(PlatformAdminEndpoints.ValidPlanCode("starter-"));
        Assert.False(PlatformAdminEndpoints.ValidPlanCode("starter--pro"));

        Assert.True(PlatformAdminEndpoints.ValidPlan("Starter", "Small clinic", 250.00m, 5));
        Assert.True(PlatformAdminEndpoints.ValidPlan("Free", null, 0m, 1));
        Assert.False(PlatformAdminEndpoints.ValidPlan("", null, 0m, 1));
        Assert.False(PlatformAdminEndpoints.ValidPlan("Starter", null, -1m, 5));
        Assert.False(PlatformAdminEndpoints.ValidPlan("Starter", null, 1.001m, 5));
        Assert.False(PlatformAdminEndpoints.ValidPlan("Starter", null, 10m, 0));

        Assert.True(PlatformAdminEndpoints.ValidClinicRequest(new PlatformCreateClinicRequest(
            "Nouakchott Dental", "Owner", "owner@example.mr", "StrongTemporaryPass_123")));
        Assert.False(PlatformAdminEndpoints.ValidClinicRequest(new PlatformCreateClinicRequest(
            "Nouakchott Dental", "Owner", "not-an-email", "StrongTemporaryPass_123")));
        Assert.False(PlatformAdminEndpoints.ValidClinicRequest(new PlatformCreateClinicRequest(
            "Nouakchott Dental", "Owner", "owner@example.mr", "short")));
        Assert.False(PlatformAdminEndpoints.ValidClinicRequest(new PlatformCreateClinicRequest(
            "Nouakchott Dental", "Owner", "Owner <owner@example.mr>", "StrongTemporaryPass_123")));
        Assert.True(PlatformAdminEndpoints.TryNormalizeEmail("Owner@example.mr", out var normalized));
        Assert.Equal("OWNER@EXAMPLE.MR", normalized);
    }

    [Fact]
    public void SubscriptionWindowMustBeEffectiveAndValid()
    {
        var now = DateTimeOffset.Parse("2026-11-22T12:00:00Z");
        Assert.True(PlatformAdminEndpoints.ValidSubscriptionWindow(
            SubscriptionStatuses.Active, now, null, now.AddDays(30), now));
        Assert.False(PlatformAdminEndpoints.ValidSubscriptionWindow(
            SubscriptionStatuses.Active, now.AddMinutes(1), null, now.AddDays(30), now));
        Assert.False(PlatformAdminEndpoints.ValidSubscriptionWindow(
            SubscriptionStatuses.Active, now, now.AddDays(7), now.AddDays(30), now));
        Assert.False(PlatformAdminEndpoints.ValidSubscriptionWindow(
            SubscriptionStatuses.Active, now, null, now, now));
        Assert.True(PlatformAdminEndpoints.ValidSubscriptionWindow(
            SubscriptionStatuses.Trial, now, now.AddDays(14), now.AddDays(30), now));
        Assert.False(PlatformAdminEndpoints.ValidSubscriptionWindow(
            SubscriptionStatuses.Trial, now, null, now.AddDays(30), now));
        Assert.False(PlatformAdminEndpoints.ValidSubscriptionWindow(
            SubscriptionStatuses.Trial, now, now, now.AddDays(30), now));
        Assert.False(PlatformAdminEndpoints.ValidSubscriptionWindow(
            SubscriptionStatuses.Trial, now, now.AddDays(14), now.AddDays(7), now));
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

        var planId = Guid.NewGuid();
        await using (var directory = MultiTenantDbContext.Create<DentalDb, TenantInfo>(directoryTenant, options))
        {
            directory.Clinics.Add(new Clinic { Id = clinicId, Name = "SYNTHETIC CLINIC A" });
            directory.SubscriptionPlans.Add(new SubscriptionPlan
            {
                Id = planId, Code = "synthetic", Name = "Synthetic Plan",
                MonthlyPriceMru = 100m, MaxUsers = 3, Active = true
            });
            directory.ClinicSubscriptions.Add(new ClinicSubscription
            {
                ClinicId = clinicId, PlanId = planId, Status = SubscriptionStatuses.Active,
                MonthlyPriceMru = 100m, MaxUsers = 3, IsCurrent = true
            });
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
            clinic.Patients.Add(new Patient
            {
                ClinicId = clinicId, OperationId = Guid.NewGuid(), Name = "SYNTHETIC PATIENT"
            });
            await clinic.SaveChangesAsync();
        }

        await using var platform = MultiTenantDbContext.Create<DentalDb, TenantInfo>(platformTenant, options);
        Assert.Single(await platform.Clinics.AsNoTracking().ToListAsync());
        Assert.Single(await platform.SubscriptionPlans.AsNoTracking().ToListAsync());
        Assert.Single(await platform.ClinicSubscriptions.AsNoTracking().ToListAsync());
        Assert.Empty(await platform.Staff.AsNoTracking().ToListAsync());
        Assert.Empty(await platform.Patients.AsNoTracking().ToListAsync());
    }
}
