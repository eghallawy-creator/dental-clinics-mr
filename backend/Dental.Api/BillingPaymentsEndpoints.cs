using System.Data;
using System.Security.Claims;
using Microsoft.EntityFrameworkCore;

namespace Dental.Api;

public static class BillingPaymentsEndpoints
{
    public static IEndpointRouteBuilder MapBillingPayments(this IEndpointRouteBuilder api)
    {
        // Separate billing picker preserves the clinical endpoint's role boundary.
        api.MapGet("/billing/patient-options", async (ClaimsPrincipal user, DentalDb db) =>
        {
            var clinic = Security.Clinic(user);
            var tenant = clinic.ToString("D");
            var patients = await db.Patients.AsNoTracking().Where(p => p.TenantId == tenant)
                .OrderBy(p => p.Name).ThenBy(p => p.Id).Take(100)
                .Select(p => new { p.Id, p.Name }).ToListAsync();
            Security.Audit(db, user, "billing.patient_options.read", "patient_directory", clinic);
            await db.SaveChangesAsync();
            return Results.Ok(patients);
        }).RequireAuthorization("billing");

        api.MapGet("/invoices", async (ClaimsPrincipal user, DentalDb db) =>
        {
            var tenant = Security.Clinic(user).ToString("D");
            var invoices = await db.Invoices.AsNoTracking().Where(i => i.TenantId == tenant)
                .OrderBy(i => i.Id).Take(100)
                .Select(i => new
                {
                    i.Id, i.PatientId, i.TotalMru, i.Description,
                    GrossPaidMru = db.Payments.Where(p => p.TenantId == tenant && p.InvoiceId == i.Id)
                        .Sum(p => (decimal?)p.AmountMru) ?? 0m,
                    RefundedMru = db.PaymentRefunds.Where(r => r.TenantId == tenant &&
                        db.Payments.Any(p => p.TenantId == tenant && p.Id == r.PaymentId && p.InvoiceId == i.Id))
                        .Sum(r => (decimal?)r.AmountMru) ?? 0m
                }).ToListAsync();
            Security.Audit(db, user, "invoice_directory.read", "clinic", Security.Clinic(user));
            await db.SaveChangesAsync();
            return Results.Ok(invoices.Select(i => new
            {
                i.Id, i.PatientId, i.TotalMru, i.Description, i.GrossPaidMru, i.RefundedMru,
                PaidMru = i.GrossPaidMru - i.RefundedMru,
                BalanceMru = i.TotalMru - i.GrossPaidMru + i.RefundedMru
            }));
        }).RequireAuthorization("billing");

        api.MapPost("/invoices", async (CreateInvoice input, ClaimsPrincipal user, DentalDb db) =>
        {
            var clinic = Security.Clinic(user);
            var tenant = clinic.ToString("D");
            if (input.OperationId == Guid.Empty || !Validation.Amount(input.TotalMru) ||
                input.Description?.Length > 500)
                return Results.BadRequest(new { error = "invalid_invoice" });
            if (!await db.Patients.AnyAsync(p => p.TenantId == tenant && p.Id == input.PatientId))
                return Results.NotFound();
            var description = input.Description?.Trim() ?? "";
            var previous = await db.Invoices.AsNoTracking().FirstOrDefaultAsync(
                i => i.TenantId == tenant && i.OperationId == input.OperationId);
            if (previous is not null)
            {
                if (previous.PatientId != input.PatientId || previous.TotalMru != input.TotalMru ||
                    previous.Description != description)
                    return Results.Conflict(new { error = "operation_payload_mismatch" });
                return Results.Ok(new { previous.Id, previous.TotalMru, repeated = true });
            }
            var invoice = new Invoice
            {
                ClinicId = clinic, PatientId = input.PatientId, OperationId = input.OperationId,
                TotalMru = input.TotalMru, Description = description
            };
            db.Invoices.Add(invoice);
            Security.Audit(db, user, "invoice.created", "invoice", invoice.Id);
            await db.SaveChangesAsync();
            return Results.Created("/api/v1/invoices/" + invoice.Id,
                new { invoice.Id, invoice.TotalMru, repeated = false });
        }).RequireAuthorization("billing");

        api.MapPost("/payments", async (CreatePayment input, ClaimsPrincipal user, DentalDb db) =>
        {
            var clinic = Security.Clinic(user);
            var tenant = clinic.ToString("D");
            if (input.OperationId == Guid.Empty || !Validation.Amount(input.AmountMru) ||
                !BillingLedgerRules.ValidMethod(input.Method))
                return Results.BadRequest();
            // SERIALIZABLE is provided by the RLS route filter, including the commit.
            var repeat = await db.Payments.AsNoTracking().FirstOrDefaultAsync(p =>
                p.TenantId == tenant && p.OperationId == input.OperationId);
            if (repeat is not null)
            {
                if (repeat.InvoiceId != input.InvoiceId || repeat.AmountMru != input.AmountMru ||
                    repeat.Method != input.Method)
                    return Results.Conflict(new { error = "operation_payload_mismatch" });
                return Results.Ok(new { repeat.Id, repeated = true });
            }
            var invoice = await db.Invoices.AsNoTracking().FirstOrDefaultAsync(i =>
                i.TenantId == tenant && i.Id == input.InvoiceId);
            if (invoice is null) return Results.NotFound();
            var grossPaid = await db.Payments.Where(p => p.TenantId == tenant && p.InvoiceId == invoice.Id)
                .SumAsync(p => (decimal?)p.AmountMru) ?? 0m;
            var refunded = await db.PaymentRefunds.Where(r => r.TenantId == tenant &&
                db.Payments.Any(p => p.TenantId == tenant && p.Id == r.PaymentId && p.InvoiceId == invoice.Id))
                .SumAsync(r => (decimal?)r.AmountMru) ?? 0m;
            if (grossPaid - refunded + input.AmountMru > invoice.TotalMru)
                return Results.Conflict(new { error = "overpayment" });
            var payment = new Payment
            {
                ClinicId = clinic, InvoiceId = invoice.Id, OperationId = input.OperationId,
                AmountMru = input.AmountMru, Method = input.Method
            };
            db.Payments.Add(payment);
            Security.Audit(db, user, "payment.created", "payment", payment.Id);
            await db.SaveChangesAsync();
            return Results.Created("/api/v1/payments/" + payment.Id + "/receipt",
                new { payment.Id, repeated = false });
        }).RequireAuthorization("billing")
            .WithMetadata(new TenantTransactionMetadata(IsolationLevel.Serializable));
        return api;
    }
}
