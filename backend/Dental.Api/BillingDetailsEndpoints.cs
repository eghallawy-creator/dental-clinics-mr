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
        routes.MapGet("/api/v1/invoices/{id:guid}", async (Guid id, ClaimsPrincipal user, DentalDb db) =>
        {
            var clinic = Security.Clinic(user);
            var tenant = clinic.ToString("D");
            var invoice = await db.Invoices.AsNoTracking()
                .Where(i => i.TenantId == tenant && i.Id == id)
                .Select(i => new { i.Id, i.PatientId, i.TotalMru, i.Description })
                .SingleOrDefaultAsync();
            if (invoice is null)
                return Results.NotFound();

            var payments = await db.Payments.AsNoTracking()
                .Where(p => p.TenantId == tenant && p.InvoiceId == id)
                .OrderBy(p => p.Id)
                .Select(p => new { p.Id, p.AmountMru, p.Method })
                .ToListAsync();
            var paid = payments.Sum(p => p.AmountMru);

            return Results.Ok(new
            {
                invoice.Id,
                invoice.PatientId,
                invoice.TotalMru,
                invoice.Description,
                PaidMru = paid,
                BalanceMru = invoice.TotalMru - paid,
                Payments = payments
            });
        }).RequireAuthorization("billing");

        return routes;
    }
}
