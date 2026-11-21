using System.Data;
using System.Net.Mail;
using System.Security.Claims;
using Microsoft.AspNetCore.Identity;
using Microsoft.EntityFrameworkCore;

namespace Dental.Api;

public sealed record CreateStaffRequest(string Name, string Email, string Password, string Role);

public static class StaffEndpoints
{
    // Five ACTIVE named accounts per clinic, including the initial owner.
    private static readonly string[] AllowedRoles =
        [Roles.Dentist, Roles.Assistant, Roles.Reception, Roles.Accountant];

    public static IEndpointRouteBuilder MapStaffRoutes(this IEndpointRouteBuilder endpoints)
    {
        endpoints.MapGet("/api/v1/staff", async (ClaimsPrincipal principal, DentalDb db) =>
        {
            var tenant = Security.Clinic(principal);
            var staff = await db.Staff.AsNoTracking()
                .Where(u => u.ClinicId == tenant && u.Active)
                .OrderBy(u => u.Name)
                .Select(u => new { u.Id, u.Name, u.Role, u.ClinicId })
                .ToListAsync();
            return Results.Ok(staff);
        }).RequireAuthorization(policy => policy.RequireRole(Roles.Owner));

        endpoints.MapPost("/api/v1/staff", async (
            CreateStaffRequest input,
            ClaimsPrincipal principal,
            DentalDb db,
            IPasswordHasher<StaffUser> hasher) =>
        {
            if (!Validation.Name(input.Name)
                || string.IsNullOrWhiteSpace(input.Email)
                || input.Email.Length > 254
                || !MailAddress.TryCreate(input.Email, out _)
                || string.IsNullOrWhiteSpace(input.Password)
                || input.Password.Length is < 12 or > 256
                || !AllowedRoles.Contains(input.Role))
                return Results.BadRequest(new { error = "invalid_staff_input" });

            var tenant = Security.Clinic(principal);
            var normalized = input.Email.Trim().ToUpperInvariant();

            // SERIALIZABLE prevents two simultaneous requests from overshooting
            // the clinic's user limit (one request may receive a retryable conflict).
            await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable);
            var clinic = await db.Clinics.SingleOrDefaultAsync(c => c.Id == tenant);
            if (clinic == null) return Results.NotFound();
            var activeCount = await db.Staff.CountAsync(u => u.ClinicId == tenant && u.Active);
            if (activeCount >= clinic.MaxUsers)
                return Results.Conflict(new { error = "clinic_user_limit_reached", limit = clinic.MaxUsers });
            if (await db.Staff.AnyAsync(u => u.EmailNormalized == normalized))
                return Results.Conflict(new { error = "email_already_used" });

            var user = new StaffUser
            {
                ClinicId = tenant,
                Name = input.Name.Trim(),
                EmailNormalized = normalized,
                Role = input.Role,
            };
            user.PasswordHash = hasher.HashPassword(user, input.Password);
            db.Staff.Add(user);
            Security.Audit(db, principal, "staff.created", "staff", user.Id);
            await db.SaveChangesAsync();
            await tx.CommitAsync();

            return Results.Created("/api/v1/staff", new { user.Id, user.Name, user.Role });
        }).RequireAuthorization(policy => policy.RequireRole(Roles.Owner));

        // Owner can immediately disable another account. The JWT handler
        // checks Active against the database on EVERY authenticated request.
        endpoints.MapPost("/api/v1/staff/{staffId:guid}/deactivate", async (
            Guid staffId, ClaimsPrincipal principal, DentalDb db) =>
        {
            var clinic = Security.Clinic(principal);
            if(staffId==Security.Actor(principal))
                return Results.Conflict(new {error="owner_cannot_deactivate_self"});
            var staff = await db.Staff.FirstOrDefaultAsync(u=>
                u.Id==staffId && u.ClinicId==clinic);
            if(staff==null)return Results.NotFound();
            if(!staff.Active)return Results.NoContent();
            staff.Active=false;
            Security.Audit(db,principal,"staff.deactivated","staff",staff.Id);
            await db.SaveChangesAsync();
            return Results.NoContent();
        }).RequireAuthorization(policy => policy.RequireRole(Roles.Owner));

        return endpoints;
    }
}
