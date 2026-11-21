using System.Security.Claims;
using Microsoft.EntityFrameworkCore;

namespace Dental.Api;

// Resource directory is intentionally limited to booking-safe metadata.
// It does not expose clinical notes, personnel emails or passwords.
public static class SchedulingResources
{
    public static IEndpointRouteBuilder MapSchedulingResources(this IEndpointRouteBuilder routes)
    {
        routes.MapGet("/api/v1/scheduling/resources", async (
            ClaimsPrincipal user, DentalDb db) =>
        {
            var clinic = Security.Clinic(user);
            var dentists = await db.Staff.AsNoTracking()
                .Where(s => s.TenantId==clinic.ToString("D") && s.Active && s.Role == Roles.Dentist)
                .OrderBy(s => s.Name)
                .Select(s => new {s.Id,s.Name}).ToListAsync();
            var chairs = await db.DentalChairs.AsNoTracking()
                .Where(c => c.TenantId==clinic.ToString("D") && c.Active)
                .OrderBy(c => c.Name)
                .Select(c => new {c.Id,c.Name}).ToListAsync();
            return Results.Ok(new {dentists,chairs});
        }).RequireAuthorization("booking");

        // Owner may register a chair in their own clinic; no clinic ID is
        // accepted from the request. Unused appointments may remain unassigned
        // in this prototype until staffing/resources are configured.
        routes.MapPost("/api/v1/scheduling/chairs", async (
            CreateDentalChair input, ClaimsPrincipal user, DentalDb db) =>
        {
            if (string.IsNullOrWhiteSpace(input.Name) || input.Name.Trim().Length > 80)
                return Results.BadRequest(new {error="invalid_chair_name"});
            var clinic = Security.Clinic(user);
            var name = input.Name.Trim();
            if (await db.DentalChairs.AnyAsync(c => c.TenantId==clinic.ToString("D") && c.Name == name))
                return Results.Conflict(new {error="chair_name_already_used"});
            var chair = new DentalChair {ClinicId=clinic,Name=name};
            db.DentalChairs.Add(chair);
            Security.Audit(db,user,"chair.created","chair",chair.Id);
            try {await db.SaveChangesAsync();}
            catch (DbUpdateException e) when (
                e.InnerException is Npgsql.PostgresException pg && pg.SqlState == "23505")
            {
                return Results.Conflict(new {error="chair_name_already_used"});
            }
            return Results.Created("/api/v1/scheduling/chairs",
                new {chair.Id,chair.Name,chair.Active});
        }).RequireAuthorization(policy => policy.RequireRole(Roles.Owner));

        return routes;
    }
}

public sealed record CreateDentalChair(string Name);
