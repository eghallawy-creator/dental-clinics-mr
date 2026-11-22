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
                .Select(i => new { i.Id, i.PatientId, i.TotalMru, i.Description, i.CreatedAt })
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
                ReceiptNumber = "RCPT-" + p.Id.ToString("N").ToUpperInvariant()
            }).ToList();
            var paid = payments.Sum(p => p.AmountMru);

            return Results.Ok(new
            {
                invoice.Id,
                invoice.PatientId,
                invoice.TotalMru,
                invoice.Description,
                invoice.CreatedAt,
                LineItems = lineItems,
                PaidMru = paid,
                BalanceMru = invoice.TotalMru - paid,
                Payments = paymentRows
            });
        }).RequireAuthorization("billing");

        // A4 invoice projection for the renderer. This is an operational invoice
        // projection only; tax breakdown/numbering must be enabled after local DGI review.
        routes.MapGet("/invoices/{id:guid}/print-data", async (
            Guid id, ClaimsPrincipal user, DentalDb db) =>
        {
            var clinic = Security.Clinic(user);
            var tenant = clinic.ToString("D");
            var invoice = await db.Invoices.AsNoTracking()
                .Where(i => i.TenantId == tenant && i.Id == id)
                .Select(i => new { i.Id, i.PatientId, i.TotalMru, i.Description, i.CreatedAt })
                .SingleOrDefaultAsync();
            if (invoice is null) return Results.NotFound();

            var patientName = await db.Patients.AsNoTracking()
                .Where(p => p.TenantId == tenant && p.Id == invoice.PatientId)
                .Select(p => p.Name).SingleOrDefaultAsync();
            if (patientName is null) return Results.NotFound();

            var lineItems = await db.TreatmentPlanItems.AsNoTracking()
                .Where(x => x.TenantId == tenant && x.InvoiceId == id)
                .OrderBy(x => x.BilledAt).ThenBy(x => x.Id)
                .Select(x => new { x.Id, x.ToothFdi, x.ProcedureName, x.FeeMru, x.BilledAt })
                .ToListAsync();
            var payments = await db.Payments.AsNoTracking()
                .Where(p => p.TenantId == tenant && p.InvoiceId == id)
                .OrderBy(p => p.CreatedAt).ThenBy(p => p.Id)
                .Select(p => new { p.Id, p.AmountMru, p.Method, p.CreatedAt })
                .ToListAsync();
            var paid = payments.Sum(p => p.AmountMru);

            Security.Audit(db, user, "invoice.print_projection.read", "invoice", id);
            await db.SaveChangesAsync();

            return Results.Ok(new
            {
                documentType = "invoice",
                documentStatus = "provisional_tax_configuration_required",
                currency = "MRU",
                invoiceNumber = "INV-" + invoice.Id.ToString("N").ToUpperInvariant(),
                invoice.Id,
                invoice.PatientId,
                patientName,
                invoice.Description,
                invoice.CreatedAt,
                lineItems,
                invoice.TotalMru,
                PaidMru = paid,
                BalanceMru = invoice.TotalMru - paid,
                Payments = payments,
                generatedAt = DateTimeOffset.UtcNow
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

            var paid = await db.Payments.AsNoTracking()
                .Where(p => p.TenantId == tenant && p.InvoiceId == invoice.Id)
                .SumAsync(p => (decimal?)p.AmountMru) ?? 0m;

            Security.Audit(db, user, "payment.receipt.read", "payment", payment.Id);
            await db.SaveChangesAsync();

            return Results.Ok(new
            {
                ReceiptNumber = "RCPT-" + payment.Id.ToString("N").ToUpperInvariant(),
                PaymentId = payment.Id,
                payment.AmountMru,
                payment.Method,
                payment.CreatedAt,
                InvoiceId = invoice.Id,
                invoice.Description,
                PatientName = patientName,
                invoice.TotalMru,
                CurrentPaidMru = paid,
                CurrentBalanceMru = invoice.TotalMru - paid
            });
        }).RequireAuthorization("billing");

        return routes;
    }
}
