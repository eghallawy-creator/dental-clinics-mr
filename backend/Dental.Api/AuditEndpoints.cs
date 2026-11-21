using System.Security.Claims;
using Microsoft.EntityFrameworkCore;

namespace Dental.Api;

/// <summary>
/// Owner-only, metadata-only, tenant-scoped security audit viewer.
/// The log never returns clinical notes, allergy names, or invoice contents.
/// This is a prototype audit trail, NOT a tamper-proof external log archive.
/// </summary>
public static class AuditEndpoints
{
    public static IEndpointRouteBuilder MapAuditEvents(this IEndpointRouteBuilder app)
    {
        app.MapGet("/api/v1/audit/events", async(
            ClaimsPrincipal principal, DentalDb db, int? limit) =>
        {
            var clinic=Security.Clinic(principal);
            var max=Math.Clamp(limit ?? 50,1,100);
            var events=await db.Audit.AsNoTracking()
                .Where(x=>x.TenantId==clinic.ToString("D"))
                .OrderByDescending(x=>x.Timestamp).ThenByDescending(x=>x.Id)
                .Take(max)
                .Select(x=>new {
                    x.Id,x.ActorId,x.Action,x.Subject,x.SubjectId,x.Timestamp
                }).ToListAsync();
            Security.Audit(db,principal,"audit_events.read","clinic",clinic);
            await db.SaveChangesAsync();
            return Results.Ok(events);
        }).RequireAuthorization(policy=>policy.RequireRole(Roles.Owner));
        return app;
    }
}
