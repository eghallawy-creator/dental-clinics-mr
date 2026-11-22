using System.Data;
using System.Security.Claims;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Routing;
using Microsoft.EntityFrameworkCore;

namespace Dental.Api;

/// <summary>
/// Converts completed, not-yet-billed treatment plan items into one immutable
/// invoice. This uses the existing tenant-protected tables; no new table or
/// cross-tenant data path is introduced.
/// </summary>
public static class TreatmentBillingRules
{
    public const int MaximumItemsPerInvoice = 25;

    public static bool ValidRequest(Guid operationId, IReadOnlyCollection<Guid>? itemIds) =>
        operationId != Guid.Empty &&
        itemIds is { Count: > 0 and <= MaximumItemsPerInvoice } &&
        itemIds.All(id => id != Guid.Empty) &&
        itemIds.Distinct().Count() == itemIds.Count;

    public static bool IsBillable(TreatmentPlanItem item) =>
        item.Status == "completed" && item.InvoiceId is null && item.BilledAt is null;
}

public static class TreatmentBillingEndpoints
{
    public static IEndpointRouteBuilder MapTreatmentBilling(this IEndpointRouteBuilder routes)
    {
        // Billing staff receive only procedure labels, FDI tooth, price and status.
        // No clinical notes, diagnoses, allergies or images are exposed.
        routes.MapGet("/api/v1/billing/patients/{patientId:guid}/billable-treatment-items",
            async (Guid patientId, ClaimsPrincipal user, DentalDb db) =>
            {
                var clinic = Security.Clinic(user);
                var tenant = clinic.ToString("D");
                if (!await db.Patients.AsNoTracking()
                    .AnyAsync(p => p.Id == patientId && p.TenantId == tenant))
                    return Results.NotFound();

                var items = await db.TreatmentPlanItems.AsNoTracking()
                    .Where(x => x.TenantId == tenant && x.PatientId == patientId &&
                        x.Status == "completed" && x.InvoiceId == null && x.BilledAt == null)
                    .OrderBy(x => x.CreatedAt).ThenBy(x => x.Id)
                    .Take(100)
                    .Select(x => new
                    {
                        x.Id, x.ToothFdi, x.ProcedureName, x.FeeMru, x.Status, x.Version
                    })
                    .ToListAsync();

                Security.Audit(db, user, "billing.treatment_items.read", "patient", patientId);
                await db.SaveChangesAsync();
                return Results.Ok(items);
            }).RequireAuthorization("billing");

        routes.MapPost("/api/v1/billing/patients/{patientId:guid}/treatment-invoices",
            async (Guid patientId, CreateTreatmentInvoice input, ClaimsPrincipal user, DentalDb db) =>
            {
                var clinic = Security.Clinic(user);
                var tenant = clinic.ToString("D");
                if (!TreatmentBillingRules.ValidRequest(input.OperationId, input.TreatmentPlanItemIds))
                    return Results.BadRequest(new { error = "invalid_treatment_invoice_request" });

                if (!await db.Patients.AsNoTracking()
                    .AnyAsync(p => p.Id == patientId && p.TenantId == tenant))
                    return Results.NotFound();

                var requestedIds = input.TreatmentPlanItemIds!;
                try
                {
                    await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable);

                    // The operation UUID is bound to the exact patient and exact
                    // set of plan items. A retry never creates a second invoice.
                    var previous = await db.Invoices.AsNoTracking().FirstOrDefaultAsync(i =>
                        i.TenantId == tenant && i.OperationId == input.OperationId);
                    if (previous is not null)
                    {
                        var previousIds = await db.TreatmentPlanItems.AsNoTracking()
                            .Where(x => x.TenantId == tenant && x.InvoiceId == previous.Id)
                            .Select(x => x.Id).ToListAsync();
                        if (previous.PatientId != patientId ||
                            !new HashSet<Guid>(previousIds).SetEquals(requestedIds))
                            return Results.Conflict(new { error = "operation_payload_mismatch" });

                        await tx.CommitAsync();
                        return Results.Ok(new
                        {
                            previous.Id,
                            previous.TotalMru,
                            repeated = true
                        });
                    }

                    var items = await db.TreatmentPlanItems
                        .Where(x => x.TenantId == tenant && x.PatientId == patientId &&
                            requestedIds.Contains(x.Id))
                        .OrderBy(x => x.CreatedAt).ThenBy(x => x.Id)
                        .ToListAsync();

                    // Return 404 if even one requested item is missing or belongs
                    // to another clinic/patient; do not reveal which one exists.
                    if (items.Count != requestedIds.Count)
                        return Results.NotFound();

                    if (items.Any(x => x.InvoiceId is not null || x.BilledAt is not null))
                        return Results.Conflict(new { error = "treatment_item_already_billed" });

                    if (items.Any(x => x.Status != "completed"))
                        return Results.Conflict(new { error = "treatment_item_not_completed" });

                    var total = items.Sum(x => x.FeeMru);
                    if (!Validation.Amount(total))
                        return Results.BadRequest(new { error = "invalid_treatment_invoice_total" });

                    var now = DateTimeOffset.UtcNow;
                    var invoice = new Invoice
                    {
                        ClinicId = clinic,
                        PatientId = patientId,
                        OperationId = input.OperationId,
                        TotalMru = total,
                        Description = "خدمات خطة العلاج (" + items.Count + " بند)"
                    };

                    // Insert the invoice first within the same transaction so the
                    // composite (ClinicId, InvoiceId) FK is valid when items update.
                    db.Invoices.Add(invoice);
                    Security.Audit(db, user, "invoice.created_from_treatment", "invoice", invoice.Id);
                    await db.SaveChangesAsync();

                    foreach (var item in items)
                    {
                        item.InvoiceId = invoice.Id;
                        item.BilledAt = now;
                        item.Version++;
                        item.UpdatedAt = now;
                        Security.Audit(db, user, "treatment_plan.billed", "treatment_plan", item.Id);
                    }

                    await db.SaveChangesAsync();
                    await tx.CommitAsync();

                    return Results.Created("/api/v1/invoices/" + invoice.Id, new
                    {
                        invoice.Id,
                        invoice.TotalMru,
                        lineItemCount = items.Count,
                        repeated = false
                    });
                }
                catch (DbUpdateConcurrencyException)
                {
                    return Results.Conflict(new { error = "treatment_item_changed_concurrently" });
                }
                catch (Exception exception) when (BookingConcurrency.IsRetryable(exception))
                {
                    // Includes PostgreSQL serialization and unique-operation races.
                    return Results.Conflict(new { error = "concurrent_treatment_invoice_retry" });
                }
            }).RequireAuthorization("billing");

        return routes;
    }
}

public sealed record CreateTreatmentInvoice(Guid OperationId, Guid[]? TreatmentPlanItemIds);
