using System.Security.Claims;
using Microsoft.EntityFrameworkCore;

namespace Dental.Api;

public sealed record PowerSyncTokenRequest(Guid DeviceId);

public static class PowerSyncTokenEndpoints
{
    public static IEndpointRouteBuilder MapPowerSyncTokenEndpoints(
        this IEndpointRouteBuilder endpoints)
    {
        endpoints.MapPost("/api/v1/sync/token", async (
            PowerSyncTokenRequest input,
            HttpContext context,
            ClaimsPrincipal principal,
            DentalDb db,
            IConfiguration configuration) =>
        {
            if (!DeviceEndpoints.IsSecureTransport(context))
                return Results.BadRequest(new { error = "sync_token_requires_https" });
            if (input.DeviceId == Guid.Empty)
                return Results.BadRequest(new { error = "registered_device_required" });

            try
            {
                var clinic = Security.Clinic(principal).ToString("D");
                var actor = Security.Actor(principal);
                var activeDevice = await db.TrustedDevices.AsNoTracking().AnyAsync(x =>
                    x.TenantId == clinic && x.UserId == actor &&
                    x.DeviceId == input.DeviceId && x.Active);
                if (!activeDevice) return Results.Forbid();

                var token = PowerSyncTokenIssuer.Issue(
                    principal, configuration, deviceId: input.DeviceId);
                Security.Audit(db, principal, "sync.token.issued", "device", input.DeviceId);
                await db.SaveChangesAsync();

                return Results.Ok(new
                {
                    accessToken = token,
                    expiresInSeconds = PowerSyncTokenIssuer.LifetimeSeconds,
                    audience = PowerSyncTokenIssuer.Audience,
                    deviceId = input.DeviceId
                });
            }
            catch (UnauthorizedAccessException)
            {
                return Results.Forbid();
            }
            catch (InvalidOperationException)
            {
                return Results.Problem(
                    title: "PowerSync token issuer is not configured",
                    statusCode: StatusCodes.Status503ServiceUnavailable);
            }
        }).RequireAuthorization("clinic_staff");

        return endpoints;
    }
}
