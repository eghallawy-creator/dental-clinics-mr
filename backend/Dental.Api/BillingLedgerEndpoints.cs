using System.Data;
using System.Security.Claims;
using Microsoft.EntityFrameworkCore;
using Microsoft.AspNetCore.Mvc;

namespace Dental.Api;

public sealed record CreatePaymentRefund(Guid OperationId, decimal AmountMru, string ReasonCode);

public static class BillingLedgerRules
{
    public static bool ValidMethod(string? method) =>
        method is "cash" or "bankily" or "masrvi" or "bank_transfer";
    public static bool ValidRefund(Guid operationId, decimal amount, string? reason) =>
        operationId != Guid.Empty && Validation.Amount(amount) &&
        reason is "duplicate_payment" or "service_cancelled" or "billing_correction" or "patient_request";
    public static string ReceiptNumber(Guid id) => "RCPT-" + id.ToString("N").ToUpperInvariant();
    public static string RefundNumber(Guid id) => "RFND-" + id.ToString("N").ToUpperInvariant();
}

public static class BillingLedgerEndpoints
{
    public static IEndpointRouteBuilder MapBillingLedger(this IEndpointRouteBuilder api)
    {
        api.MapPost("/payments/{id:guid}/refunds", CreateRefundAsync)
            .RequireAuthorization(policy => policy.RequireRole(Roles.Owner, Roles.Accountant))
            .WithMetadata(new TenantTransactionMetadata(IsolationLevel.Serializable));

        api.MapGet("/payments/{id:guid}/refunds", async (Guid id, ClaimsPrincipal user, DentalDb db) =>
        {
            var tenant = Security.Clinic(user).ToString("D");
            if (!await db.Payments.AsNoTracking().AnyAsync(p => p.TenantId == tenant && p.Id == id))
                return Results.NotFound();
            var refunds = await db.PaymentRefunds.AsNoTracking()
                .Where(r => r.TenantId == tenant && r.PaymentId == id)
                .OrderBy(r => r.CreatedAt).ThenBy(r => r.Id)
                .Select(r => new { r.Id, r.PaymentId, r.AmountMru, r.ReasonCode, r.CreatedAt }).ToListAsync();
            Security.Audit(db, user, "payment.refunds.read", "payment", id);
            await db.SaveChangesAsync();
            return Results.Ok(refunds.Select(r => new
            {
                r.Id, r.PaymentId, r.AmountMru, r.ReasonCode, r.CreatedAt,
                RefundNumber = BillingLedgerRules.RefundNumber(r.Id), Currency = "MRU"
            }));
        }).RequireAuthorization("billing");

        // Cash-movement report only. This is not a chart of accounts or a tax return.
        api.MapGet("/reports/cash-movements", async (
            [FromQuery(Name = "from")] DateTimeOffset reportFrom,
            [FromQuery(Name = "until")] DateTimeOffset reportUntil, ClaimsPrincipal user, DentalDb db) =>
        {
            if (reportUntil <= reportFrom || reportUntil - reportFrom > TimeSpan.FromDays(366))
                return Results.BadRequest(new { error = "invalid_report_range" });
            reportFrom = reportFrom.ToUniversalTime();
            reportUntil = reportUntil.ToUniversalTime();
            var tenant = Security.Clinic(user).ToString("D");
            var receipts = await db.Payments.AsNoTracking()
                .Where(p => p.TenantId == tenant && p.CreatedAt >= reportFrom && p.CreatedAt < reportUntil)
                .GroupBy(p => p.Method)
                .Select(g => new { Method = g.Key, Amount = g.Sum(p => p.AmountMru), Count = g.Count() })
                .ToListAsync();
            var refunds = await (from r in db.PaymentRefunds.AsNoTracking()
                join p in db.Payments.AsNoTracking() on new { r.TenantId, Id = r.PaymentId }
                    equals new { p.TenantId, p.Id }
                where r.TenantId == tenant && p.TenantId == tenant && r.CreatedAt >= reportFrom && r.CreatedAt < reportUntil
                group r by p.Method into g
                select new { Method = g.Key, Amount = g.Sum(r => r.AmountMru), Count = g.Count() })
                .ToListAsync();
            var methods = receipts.Select(r => r.Method).Concat(refunds.Select(r => r.Method))
                .Distinct(StringComparer.Ordinal).Order(StringComparer.Ordinal);
            Security.Audit(db, user, "billing.cash_movements.read", "clinic", Security.Clinic(user));
            await db.SaveChangesAsync();
            return Results.Ok(new
            {
                From = reportFrom, Until = reportUntil, Currency = "MRU",
                GrossReceivedMru = receipts.Sum(r => r.Amount),
                RefundedMru = refunds.Sum(r => r.Amount),
                NetReceivedMru = receipts.Sum(r => r.Amount) - refunds.Sum(r => r.Amount),
                Methods = methods.Select(method => new
                {
                    Method = method,
                    GrossReceivedMru = receipts.Where(r => r.Method == method).Sum(r => r.Amount),
                    RefundedMru = refunds.Where(r => r.Method == method).Sum(r => r.Amount),
                    ReceiptCount = receipts.Where(r => r.Method == method).Sum(r => r.Count),
                    RefundCount = refunds.Where(r => r.Method == method).Sum(r => r.Count)
                })
            });
        }).RequireAuthorization(policy => policy.RequireRole(Roles.Owner, Roles.Accountant));
        return api;
    }

    public static async Task<IResult> CreateRefundAsync(
        Guid id, CreatePaymentRefund input, ClaimsPrincipal user, DentalDb db)
    {
        if (!BillingLedgerRules.ValidRefund(input.OperationId, input.AmountMru, input.ReasonCode))
            return Results.BadRequest(new { error = "invalid_refund" });
        var clinic = Security.Clinic(user);
        var tenant = clinic.ToString("D");
        var previous = await db.PaymentRefunds.AsNoTracking().SingleOrDefaultAsync(r =>
            r.TenantId == tenant && r.OperationId == input.OperationId);
        if (previous is not null)
        {
            if (previous.PaymentId != id || previous.AmountMru != input.AmountMru ||
                previous.ReasonCode != input.ReasonCode)
                return Results.Conflict(new { error = "operation_payload_mismatch" });
            return Results.Ok(new
            {
                previous.Id, previous.PaymentId, previous.AmountMru,
                RefundNumber = BillingLedgerRules.RefundNumber(previous.Id), repeated = true
            });
        }
        var payment = await db.Payments.AsNoTracking().SingleOrDefaultAsync(p =>
            p.TenantId == tenant && p.Id == id);
        if (payment is null) return Results.NotFound();
        var refunded = await db.PaymentRefunds.AsNoTracking().Where(r =>
            r.TenantId == tenant && r.PaymentId == id).SumAsync(r => (decimal?)r.AmountMru) ?? 0m;
        if (refunded + input.AmountMru > payment.AmountMru)
            return Results.Conflict(new { error = "refund_exceeds_payment" });
        var refund = new PaymentRefund
        {
            ClinicId = clinic, PaymentId = id, OperationId = input.OperationId,
            AmountMru = input.AmountMru, ReasonCode = input.ReasonCode, ActorId = Security.Actor(user)
        };
        db.PaymentRefunds.Add(refund);
        Security.Audit(db, user, "payment.refunded", "payment_refund", refund.Id);
        await db.SaveChangesAsync();
        return Results.Created("/api/v1/payments/" + id + "/refunds", new
        {
            refund.Id, refund.PaymentId, refund.AmountMru,
            RefundNumber = BillingLedgerRules.RefundNumber(refund.Id), repeated = false
        });
    }
}
