using System.Security.Claims;
using Microsoft.AspNetCore.Identity;
using Microsoft.AspNetCore.RateLimiting;
using Microsoft.EntityFrameworkCore;

namespace Dental.Api;

public sealed record PlatformLoginRequest(string Email, string Password);
public sealed record ClinicLifecycleRequest(string? Reason);

/// <summary>
/// Platform control plane. Responses are limited to clinic-directory metadata and
/// aggregate active-account counts; no patient, visit, image, diagnosis or invoice
/// content is available from these routes.
/// </summary>
public static class PlatformAdminEndpoints
{
    public static bool ValidReason(string? reason) =>
        !string.IsNullOrWhiteSpace(reason) &&
        reason.Trim().Length is >= 5 and <= 300;

    public static IEndpointRouteBuilder MapPlatformAdminRoutes(this IEndpointRouteBuilder endpoints)
    {
        endpoints.MapPost("/api/v1/platform/auth/login", async (
            PlatformLoginRequest input,
            DentalDb db,
            IPasswordHasher<PlatformAdmin> hasher,
            IConfiguration config) =>
        {
            if (string.IsNullOrWhiteSpace(input.Email) ||
                string.IsNullOrWhiteSpace(input.Password) ||
                input.Email.Length > 254)
                return Results.Unauthorized();

            var email = input.Email.Trim().ToUpperInvariant();
            var admin = await db.PlatformAdmins.AsNoTracking()
                .FirstOrDefaultAsync(x => x.EmailNormalized == email && x.Active);
            if (admin is null ||
                hasher.VerifyHashedPassword(admin, admin.PasswordHash, input.Password) ==
                PasswordVerificationResult.Failed)
                return Results.Unauthorized();

            return Results.Ok(new
            {
                accessToken = Security.PlatformToken(admin, config),
                expiresInSeconds = 1800,
                role = Roles.PlatformAdmin,
                scope = "platform"
            });
        }).RequireRateLimiting("login");

        endpoints.MapGet("/api/v1/platform/overview", async (DentalDb db) =>
        {
            var totalClinics = await db.Clinics.CountAsync();
            var activeClinics = await db.Clinics.CountAsync(x => x.Status == ClinicStatuses.Active);
            var suspendedClinics = await db.Clinics.CountAsync(x => x.Status == ClinicStatuses.Suspended);
            // Aggregate only. No staff identity, email, role or other user-level fields leave the database.
            var activeStaff = await db.Staff.IgnoreQueryFilters().CountAsync(x => x.Active);
            return Results.Ok(new { totalClinics, activeClinics, suspendedClinics, activeStaff });
        }).RequireAuthorization("platform_admin");

        endpoints.MapGet("/api/v1/platform/clinics", async (
            DentalDb db, string? status, int? limit) =>
        {
            var normalizedStatus = string.IsNullOrWhiteSpace(status) || status == "all"
                ? null
                : status.Trim().ToLowerInvariant();
            if (normalizedStatus is not null &&
                normalizedStatus is not (ClinicStatuses.Active or ClinicStatuses.Suspended))
                return Results.BadRequest(new { error = "invalid_clinic_status" });

            var max = Math.Clamp(limit ?? 50, 1, 100);
            var query = db.Clinics.AsNoTracking();
            if (normalizedStatus is not null)
                query = query.Where(x => x.Status == normalizedStatus);

            var clinics = await query.OrderByDescending(x => x.CreatedAt)
                .ThenBy(x => x.Id).Take(max)
                .Select(x => new
                {
                    x.Id, x.Name, x.Status, x.CreatedAt, x.MaxUsers,
                    x.SuspendedAt, x.SuspensionReason, x.Version
                }).ToListAsync();

            // This is the sole cross-clinic Staff query: a grouped count only.
            // IgnoreQueryFilters must never be used here to return staff or clinical rows.
            var counts = await db.Staff.IgnoreQueryFilters().AsNoTracking()
                .Where(x => x.Active)
                .GroupBy(x => x.TenantId)
                .Select(group => new { TenantId = group.Key, Count = group.Count() })
                .ToListAsync();

            var items = clinics.Select(clinic => new
            {
                clinic.Id, clinic.Name, clinic.Status, clinic.CreatedAt, clinic.MaxUsers,
                clinic.SuspendedAt, clinic.SuspensionReason, clinic.Version,
                ActiveStaffCount = counts.FirstOrDefault(x =>
                    x.TenantId == clinic.Id.ToString("D"))?.Count ?? 0
            });
            return Results.Ok(new { items });
        }).RequireAuthorization("platform_admin");

        endpoints.MapPost("/api/v1/platform/clinics/{id:guid}/suspend", async (
            Guid id, ClinicLifecycleRequest input, ClaimsPrincipal principal, DentalDb db) =>
            await ChangeClinicStatus(id, input, principal, db, suspend: true))
            .RequireAuthorization("platform_admin");

        endpoints.MapPost("/api/v1/platform/clinics/{id:guid}/reactivate", async (
            Guid id, ClinicLifecycleRequest input, ClaimsPrincipal principal, DentalDb db) =>
            await ChangeClinicStatus(id, input, principal, db, suspend: false))
            .RequireAuthorization("platform_admin");

        endpoints.MapGet("/api/v1/platform/audit", async (DentalDb db, int? limit) =>
        {
            var max = Math.Clamp(limit ?? 50, 1, 100);
            var events = await db.PlatformAuditEvents.AsNoTracking()
                .OrderByDescending(x => x.Timestamp).ThenByDescending(x => x.Id)
                .Take(max)
                .Select(x => new
                {
                    x.Id, x.ActorId, x.ClinicId, x.Action, x.Reason, x.Timestamp
                }).ToListAsync();
            return Results.Ok(new { items = events });
        }).RequireAuthorization("platform_admin");

        return endpoints;
    }

    private static async Task<IResult> ChangeClinicStatus(
        Guid id, ClinicLifecycleRequest input, ClaimsPrincipal principal,
        DentalDb db, bool suspend)
    {
        if (!ValidReason(input.Reason))
            return Results.BadRequest(new { error = "invalid_reason", minimumLength = 5, maximumLength = 300 });

        var clinic = await db.Clinics.SingleOrDefaultAsync(x => x.Id == id);
        if (clinic is null)
            return Results.NotFound();

        var expected = suspend ? ClinicStatuses.Active : ClinicStatuses.Suspended;
        if (!string.Equals(clinic.Status, expected, StringComparison.Ordinal))
            return Results.Conflict(new
            {
                error = "invalid_clinic_state",
                clinicStatus = clinic.Status
            });

        var now = DateTimeOffset.UtcNow;
        clinic.Status = suspend ? ClinicStatuses.Suspended : ClinicStatuses.Active;
        clinic.SuspendedAt = suspend ? now : null;
        clinic.SuspensionReason = suspend ? input.Reason!.Trim() : null;
        clinic.Version++;

        db.PlatformAuditEvents.Add(new PlatformAuditEvent
        {
            ActorId = Security.Actor(principal),
            ClinicId = clinic.Id,
            Action = suspend ? "clinic.suspended" : "clinic.reactivated",
            Reason = input.Reason!.Trim(),
            Timestamp = now
        });

        try
        {
            await db.SaveChangesAsync();
        }
        catch (DbUpdateConcurrencyException)
        {
            return Results.Conflict(new { error = "concurrent_clinic_lifecycle_change" });
        }

        return Results.Ok(new { clinicId = clinic.Id, status = clinic.Status, clinic.Version });
    }
}
