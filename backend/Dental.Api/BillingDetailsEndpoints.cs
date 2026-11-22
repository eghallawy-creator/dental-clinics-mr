using System.Security.Claims;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Routing;
using Microsoft.EntityFrameworkCore;

namespace Dental.Api;

public static class BillingDetailsEndpoints
{
    public static IEndpointRouteBuilder MapBillingDetails(this IEndpointRouteBuilder routes)
    {
        // Billing-only metadata; no diagnoses, visit notes, alerts or images.
        routes.MapGet("/invoices/{id:guid}", async (Guid id, ClaimsPrincipal user, DentalDb db) =>
        {
            var clinic = Security.Clinic(user);
            var tenant = clinic.ToString("D");
            var invoice = await db.Invoices.AsNoTracking()
                .Where(i => i.TenantId == tenant && i.Id == id)
                .Select(i => new { i.Id, i.PatientId, i.TotalMru, i.Description })
                .SingleOrDefaultAsync();
            if (invoice is null)
                return Results.NotFound();

            var lineItems = await db.TreatmentPlanItems.AsNoTracking()
                .Where(x => x.TenantId == tenant && x.InvoiceId == id)
                .OrderBy(x => x.BilledAt).ThenBy(x => x.Id)
                .Select(x => new
                {
                    x.Id, x.ToothFdi, x.ProcedureName, x.FeeMru, x.Status, x.BilledAt
                })
                .ToListAsync();

            var payments = await db.Payments.AsNoTracking()
                .Where(p => p.TenantId == tenant && p.InvoiceId == id)
                .OrderBy(p => p.CreatedAt).ThenBy(p => p.Id)
                .Select(p => new { p.Id, p.AmountMru, p.Method, p.CreatedAt })
                .ToListAsync();
            var paymentRows = payments.Select(p => new
            {
                p.Id, p.AmountMru, p.Method, p.CreatedAt,
                ReceiptNumber = BillingLedgerRules.ReceiptNumber(p.Id)
            }).ToList();
            var refunds = await db.PaymentRefunds.AsNoTracking()
                .Where(r => r.TenantId == tenant &&
                    db.Payments.Any(p => p.TenantId == tenant && p.Id == r.PaymentId && p.InvoiceId == id))
                .OrderBy(r => r.CreatedAt).ThenBy(r => r.Id)
                .Select(r => new { r.Id, r.PaymentId, r.AmountMru, r.ReasonCode, r.CreatedAt })
                .ToListAsync();
            var grossPaid = payments.Sum(p => p.AmountMru);
            var refunded = refunds.Sum(r => r.AmountMru);
            var paid = grossPaid - refunded;
            Security.Audit(db, user, "invoice.read", "invoice", id);
            await db.SaveChangesAsync();

            return Results.Ok(new
            {
                invoice.Id,
                invoice.PatientId,
                invoice.TotalMru,
                invoice.Description,
                LineItems = lineItems,
                Currency = "MRU",
                GrossPaidMru = grossPaid,
                RefundedMru = refunded,
                Refunds = refunds,
                PaidMru = paid,
                BalanceMru = invoice.TotalMru - paid,
                Payments = paymentRows
            });
        }).RequireAuthorization("billing");

        // A receipt is a stable, read-only rendering of an immutable payment row.
        // The full payment UUID is used as its unique reference; no sequence race.
        routes.MapGet("/payments/{id:guid}/receipt", async (
            Guid id, ClaimsPrincipal user, DentalDb db) =>
        {
            var clinic = Security.Clinic(user);
            var tenant = clinic.ToString("D");
            var payment = await db.Payments.AsNoTracking()
                .Where(p => p.TenantId == tenant && p.Id == id)
                .Select(p => new { p.Id, p.InvoiceId, p.AmountMru, p.Method, p.CreatedAt })
                .SingleOrDefaultAsync();
            if (payment is null)
                return Results.NotFound();

            var invoice = await db.Invoices.AsNoTracking()
                .Where(i => i.TenantId == tenant && i.Id == payment.InvoiceId)
                .Select(i => new { i.Id, i.PatientId, i.TotalMru, i.Description })
                .SingleOrDefaultAsync();
            if (invoice is null)
                return Results.NotFound();

            var patientName = await db.Patients.AsNoTracking()
                .Where(p => p.TenantId == tenant && p.Id == invoice.PatientId)
                .Select(p => p.Name)
                .SingleOrDefaultAsync();
            if (patientName is null)
                return Results.NotFound();

            var grossPaid = await db.Payments.AsNoTracking()
                .Where(p => p.TenantId == tenant && p.InvoiceId == invoice.Id)
                .SumAsync(p => (decimal?)p.AmountMru) ?? 0m;
            var refunded = await db.PaymentRefunds.AsNoTracking()
                .Where(r => r.TenantId == tenant && db.Payments.Any(p =>
                    p.TenantId == tenant && p.Id == r.PaymentId && p.InvoiceId == invoice.Id))
                .SumAsync(r => (decimal?)r.AmountMru) ?? 0m;
            var paid = grossPaid - refunded;

            Security.Audit(db, user, "payment.receipt.read", "payment", payment.Id);
            await db.SaveChangesAsync();

            return Results.Ok(new
            {
                ReceiptNumber = BillingLedgerRules.ReceiptNumber(payment.Id),
                PaymentId = payment.Id,
                payment.AmountMru,
                payment.Method,
                payment.CreatedAt,
                InvoiceId = invoice.Id,
                invoice.Description,
                PatientName = patientName,
                invoice.TotalMru,
                Currency = "MRU",
                CurrentRefundedMru = refunded,
                CurrentPaidMru = paid,
                CurrentBalanceMru = invoice.TotalMru - paid
            });
        }).RequireAuthorization("billing");

        return routes;
    }
}
