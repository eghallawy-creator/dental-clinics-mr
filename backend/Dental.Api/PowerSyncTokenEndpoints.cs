using System.Security.Claims;

namespace Dental.Api;

public static class PowerSyncTokenEndpoints
{
    public static IEndpointRouteBuilder MapPowerSyncTokenEndpoints(
        this IEndpointRouteBuilder endpoints)
    {
        endpoints.MapPost("/api/v1/sync/token", (
            ClaimsPrincipal principal,
            IConfiguration configuration) =>
        {
            try
            {
                var token = PowerSyncTokenIssuer.Issue(principal, configuration);
                return Results.Ok(new
                {
                    accessToken = token,
                    expiresInSeconds = PowerSyncTokenIssuer.LifetimeSeconds,
                    audience = PowerSyncTokenIssuer.Audience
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
        }).RequireAuthorization();

        return endpoints;
    }
}
