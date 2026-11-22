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
            HttpRequest request,
            ClaimsPrincipal principal,
            DentalDb db,
            IConfiguration configuration) =>
        {
            try
            {
                PowerSyncTokenRequest? input = null;
                if (request.ContentLength is > 0)
                    input = await request.ReadFromJsonAsync<PowerSyncTokenRequest>();

                Guid? deviceId = input?.DeviceId;
                if (deviceId.HasValue)
                {
                    var clinic = Security.Clinic(principal).ToString("D");
                    var actor = Security.Actor(principal);
                    var activeDevice = await db.TrustedDevices.AsNoTracking().AnyAsync(x =>
                        x.TenantId == clinic && x.UserId == actor &&
                        x.DeviceId == deviceId.Value && x.Active);
                    if (!activeDevice) return Results.Forbid();
                }

                var token = PowerSyncTokenIssuer.Issue(
                    principal, configuration, deviceId: deviceId);
                var syncSessionId = deviceId ?? Guid.NewGuid();
                Security.Audit(
                    db,
                    principal,
                    "sync.token.issued",
                    deviceId.HasValue ? "device" : "sync_session",
                    syncSessionId);
                await db.SaveChangesAsync();

                return Results.Ok(new
                {
                    accessToken = token,
                    expiresInSeconds = PowerSyncTokenIssuer.LifetimeSeconds,
                    audience = PowerSyncTokenIssuer.Audience,
                    deviceId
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
