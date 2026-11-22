using Npgsql;

namespace Dental.Api;

public static class ReadinessEndpoints
{
    public static IEndpointRouteBuilder MapReadiness(this IEndpointRouteBuilder routes)
    {
        // Liveness is /health. Readiness additionally verifies the runtime database
        // connection; it returns no tenant rows, exception text or connection details.
        routes.MapGet("/health/ready", async (HttpContext context, IConfiguration config) =>
        {
            context.Response.Headers.CacheControl = "no-store";
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(context.RequestAborted);
            timeout.CancelAfter(TimeSpan.FromSeconds(3));
            try
            {
                await using var connection = new NpgsqlConnection(config.GetConnectionString("Default"));
                await connection.OpenAsync(timeout.Token);
                await using var command = new NpgsqlCommand("SELECT 1", connection) { CommandTimeout = 2 };
                await command.ExecuteScalarAsync(timeout.Token);
                return Results.Ok(new { status = "ready" });
            }
            catch (Exception exception) when (exception is NpgsqlException or OperationCanceledException)
            {
                return Results.StatusCode(StatusCodes.Status503ServiceUnavailable);
            }
        }).AllowAnonymous();
        return routes;
    }
}
