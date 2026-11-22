using System.Data;
using System.Net.Mail;
using System.Security.Claims;
using Microsoft.AspNetCore.Identity;
using Microsoft.EntityFrameworkCore;
using Npgsql;

namespace Dental.Api;

public sealed record CreateStaffRequest(string Name, string Email, string Password, string Role);

public static class StaffEndpoints
{
    // Five ACTIVE named accounts per clinic, including the initial owner.
    private static readonly string[] AllowedRoles =
        [Roles.Dentist, Roles.Assistant, Roles.Reception, Roles.Accountant];

    public static IEndpointRouteBuilder MapStaffRoutes(this IEndpointRouteBuilder endpoints)
    {
        endpoints.MapGet("staff", async (ClaimsPrincipal principal, DentalDb db) =>
        {
            var tenant = Security.Clinic(principal);
            var staff = await db.Staff.AsNoTracking()
                .Where(u => u.TenantId==tenant.ToString("D") && u.Active)
                .OrderBy(u => u.Name)
                .Select(u => new { u.Id, u.Name, u.Role, ClinicId = u.TenantId })
                .ToListAsync();
            return Results.Ok(staff);
        }).RequireAuthorization(policy => policy.RequireRole(Roles.Owner));

        endpoints.MapPost("staff", async (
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
            var clinic = await db.Clinics.SingleOrDefaultAsync(c => c.Id == tenant);
            if (clinic == null) return Results.NotFound();
            var activeCount = await db.Staff.CountAsync(u => u.TenantId==tenant.ToString("D") && u.Active);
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
            try
            {
                await db.SaveChangesAsync();
            }
            catch (DbUpdateException exception) when (
                exception.InnerException is PostgresException postgres &&
                postgres.SqlState == "23505" &&
                postgres.ConstraintName == "IX_Staff_EmailNormalized")
            {
                // Email is globally unique for unambiguous login, while RLS intentionally
                // hides other clinics' Staff rows from this endpoint's duplicate pre-check.
                return Results.Conflict(new { error = "email_already_used" });
            }

            return Results.Created("/api/v1/staff", new { user.Id, user.Name, user.Role });
        }).RequireAuthorization(policy => policy.RequireRole(Roles.Owner))
          .WithMetadata(new TenantTransactionMetadata(IsolationLevel.Serializable));

        endpoints.MapPost("staff/{id:guid}/deactivate", async (
            Guid id, ClaimsPrincipal principal, DentalDb db) =>
        {
            var clinic=Security.Clinic(principal);
            if(id==Security.Actor(principal))
                return Results.Conflict(new{error="cannot_deactivate_own_account"});
            var user=await db.Staff.FirstOrDefaultAsync(
                u=>u.TenantId==clinic.ToString("D")&&u.Id==id);
            if(user==null)return Results.NotFound();
            if(!user.Active)return Results.NoContent();
            user.Active=false;
            Security.Audit(db,principal,"staff.deactivated","staff",id);
            await db.SaveChangesAsync();
            return Results.NoContent();
        }).RequireAuthorization(policy=>policy.RequireRole(Roles.Owner));

        return endpoints;
    }
}
