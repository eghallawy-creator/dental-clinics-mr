using System.Security.Claims;
using Microsoft.EntityFrameworkCore;

namespace Dental.Api;

public sealed record PowerSyncTokenRequest(Guid DeviceId);

public static class PowerSyncTokenEndpoints
{
    public static IEndpointRouteBuilder MapPowerSyncJwksEndpoint(
        this IEndpointRouteBuilder endpoints)
    {
        endpoints.MapGet("/sync/jwks", (
            HttpContext context,
            IServiceProvider services) =>
        {
            var signer = services.GetService<PowerSyncTokenService>();
            if (signer is null)
                return Results.StatusCode(StatusCodes.Status503ServiceUnavailable);

            context.Response.Headers["Cache-Control"] = "public, max-age=60, must-revalidate";
            return Results.Ok(signer.PublicJwks());
        }).AllowAnonymous();

        return endpoints;
    }

    public static IEndpointRouteBuilder MapPowerSyncTokenEndpoint(
        this IEndpointRouteBuilder endpoints)
    {
        endpoints.MapPost("/sync/token", async (
            PowerSyncTokenRequest input,
            HttpContext context,
            ClaimsPrincipal principal,
            DentalDb db,
            IServiceProvider services) =>
        {
            if (!DeviceEndpoints.IsSecureTransport(context))
                return Results.BadRequest(new { error = "sync_token_requires_https" });
            if (input.DeviceId == Guid.Empty)
                return Results.BadRequest(new { error = "registered_device_required" });

            var signer = services.GetService<PowerSyncTokenService>();
            if (signer is null)
                return Results.StatusCode(StatusCodes.Status503ServiceUnavailable);

            Guid clinicId;
            Guid actorId;
            try
            {
                clinicId = Security.Clinic(principal);
                actorId = Security.Actor(principal);
            }
            catch (UnauthorizedAccessException)
            {
                return Results.Forbid();
            }
            var clinicText = clinicId.ToString("D");
            var staff = await db.Staff.AsNoTracking().FirstOrDefaultAsync(x =>
                x.Id == actorId && x.TenantId == clinicText);
            if (staff is null || !staff.Active || !PowerSyncTokenService.CanSyncRole(staff.Role))
                return Results.Forbid();

            var clinic = await db.Clinics.AsNoTracking()
                .FirstOrDefaultAsync(x => x.Id == clinicId);
            if (clinic is null || clinic.Status != ClinicStatuses.Active)
                return Results.Forbid();
            var device = await db.TrustedDevices.FirstOrDefaultAsync(x =>
                x.TenantId == clinicText &&
                x.UserId == actorId &&
                x.DeviceId == input.DeviceId &&
                x.Active);
            if (device is null)
                return Results.Json(new { error = "device_not_active" }, statusCode: StatusCodes.Status403Forbidden);

            try
            {
                var token = signer.Issue(actorId, clinicId, input.DeviceId, staff.Role);
                device.LastSeenAt = DateTimeOffset.UtcNow;
                device.Version++;
                Security.Audit(db, principal, "sync.token.issued", "device", input.DeviceId);
                await db.SaveChangesAsync(context.RequestAborted);

                context.Response.Headers.CacheControl = "no-store, no-cache, max-age=0";
                context.Response.Headers.Pragma = "no-cache";
                return Results.Ok(new
                {
                    accessToken = token,
                    expiresInSeconds = PowerSyncTokenService.TokenLifetimeSeconds,
                    audience = signer.Audience,
                    endpoint = signer.Endpoint,
                    deviceId = input.DeviceId
                });
            }
            catch (UnauthorizedAccessException)
            {
                return Results.Forbid();
            }
            catch (InvalidOperationException)
            {
                return Results.StatusCode(StatusCodes.Status503ServiceUnavailable);
            }
        }).RequireAuthorization("clinic_staff").RequireRateLimiting("sync-token");

        return endpoints;
    }
}
