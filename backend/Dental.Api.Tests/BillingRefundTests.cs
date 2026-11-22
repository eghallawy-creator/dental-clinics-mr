using System.Security.Claims;
using Dental.Api;
using Finbuckle.MultiTenant.Abstractions;
using Finbuckle.MultiTenant.EntityFrameworkCore;
using Microsoft.AspNetCore.Http;
using Microsoft.EntityFrameworkCore;
using Xunit;

namespace Dental.Api.Tests;

public sealed class BillingRefundTests
{
    private static DentalDb Open(DbContextOptions<DentalDb> options, Guid clinic) =>
        MultiTenantDbContext.Create<DentalDb, TenantInfo>(new TenantInfo
        {
            Id = clinic.ToString("D"), Identifier = clinic.ToString("D")
        }, options);

    private static ClaimsPrincipal User(Guid clinic) => new(new ClaimsIdentity(new[]
    {
        new Claim("clinic_id", clinic.ToString("D")),
        new Claim("sub", Guid.NewGuid().ToString("D")),
        new Claim(ClaimTypes.Role, Roles.Accountant)
    }, "test"));

    [Fact]
    public async Task PartialRefundRetryDoesNotDuplicateLedgerOrAuditAndChangedPayloadConflicts()
    {
        var clinic = Guid.NewGuid();
        var options = new DbContextOptionsBuilder<DentalDb>()
            .UseInMemoryDatabase("refund-" + Guid.NewGuid()).Options;
        using var db = Open(options, clinic);
        var payment = new Payment { ClinicId = clinic, AmountMru = 100m, OperationId = Guid.NewGuid() };
        db.Payments.Add(payment);
        await db.SaveChangesAsync();
        var operation = Guid.NewGuid();
        var request = new CreatePaymentRefund(operation, 30m, "billing_correction");
        var user = User(clinic);
        var first = await BillingLedgerEndpoints.CreateRefundAsync(payment.Id, request, user, db);
        Assert.Equal(201, ((IStatusCodeHttpResult)first).StatusCode);
        var repeat = await BillingLedgerEndpoints.CreateRefundAsync(payment.Id, request, user, db);
        Assert.Equal(200, ((IStatusCodeHttpResult)repeat).StatusCode);
        var changed = await BillingLedgerEndpoints.CreateRefundAsync(payment.Id,
            request with { AmountMru = 31m }, user, db);
        Assert.Equal(409, ((IStatusCodeHttpResult)changed).StatusCode);
        Assert.Single(await db.PaymentRefunds.ToListAsync());
        Assert.Single(await db.Audit.ToListAsync());
        Assert.Equal(100m, (await db.Payments.SingleAsync()).AmountMru);
    }

    [Fact]
    public async Task CumulativeRefundCannotExceedOriginalPayment()
    {
        var clinic = Guid.NewGuid();
        var options = new DbContextOptionsBuilder<DentalDb>()
            .UseInMemoryDatabase("refund-" + Guid.NewGuid()).Options;
        using var db = Open(options, clinic);
        var payment = new Payment { ClinicId = clinic, AmountMru = 100m, OperationId = Guid.NewGuid() };
        db.Payments.Add(payment);
        await db.SaveChangesAsync();
        var user = User(clinic);
        var first = await BillingLedgerEndpoints.CreateRefundAsync(payment.Id,
            new(Guid.NewGuid(), 70m, "patient_request"), user, db);
        Assert.Equal(201, ((IStatusCodeHttpResult)first).StatusCode);
        var tooMuch = await BillingLedgerEndpoints.CreateRefundAsync(payment.Id,
            new(Guid.NewGuid(), 30.01m, "patient_request"), user, db);
        Assert.Equal(409, ((IStatusCodeHttpResult)tooMuch).StatusCode);
        var remainder = await BillingLedgerEndpoints.CreateRefundAsync(payment.Id,
            new(Guid.NewGuid(), 30m, "patient_request"), user, db);
        Assert.Equal(201, ((IStatusCodeHttpResult)remainder).StatusCode);
        Assert.Equal(100m, await db.PaymentRefunds.SumAsync(r => r.AmountMru));
        Assert.Equal(2, await db.Audit.CountAsync());
    }

    [Fact]
    public async Task AnotherClinicCannotRefundOrDetectForeignPayment()
    {
        var clinic = Guid.NewGuid();
        var otherClinic = Guid.NewGuid();
        var options = new DbContextOptionsBuilder<DentalDb>()
            .UseInMemoryDatabase("refund-" + Guid.NewGuid()).Options;
        var payment = new Payment { ClinicId = clinic, AmountMru = 100m, OperationId = Guid.NewGuid() };
        using (var seed = Open(options, clinic))
        {
            seed.Payments.Add(payment);
            await seed.SaveChangesAsync();
        }
        using var foreign = Open(options, otherClinic);
        var result = await BillingLedgerEndpoints.CreateRefundAsync(payment.Id,
            new(Guid.NewGuid(), 1m, "patient_request"), User(otherClinic), foreign);
        Assert.Equal(404, ((IStatusCodeHttpResult)result).StatusCode);
        Assert.Empty(await foreign.PaymentRefunds.ToListAsync());
        Assert.Empty(await foreign.Audit.ToListAsync());
    }

    [Theory]
    [InlineData(0, "patient_request")]
    [InlineData(-1, "patient_request")]
    [InlineData(0.001, "patient_request")]
    [InlineData(100000001, "patient_request")]
    [InlineData(1, "unbounded clinical note")]
    public void RejectsNonCurrencyAmountsAndFreeTextReasons(decimal amount, string reason)
    {
        Assert.False(BillingLedgerRules.ValidRefund(Guid.NewGuid(), amount, reason));
    }
}
