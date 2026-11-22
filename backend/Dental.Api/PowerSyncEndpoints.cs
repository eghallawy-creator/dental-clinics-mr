using System.Security.Claims;
using Microsoft.EntityFrameworkCore;

namespace Dental.Api;

public sealed record RegisterSyncDevice(Guid DeviceId, string? DeviceName);
public sealed record SyncTokenRequest(Guid DeviceId);

public static class SyncDeviceRules
{
    public static bool ValidDeviceName(string? value) =>
        !string.IsNullOrWhiteSpace(value) &&
        value.Trim().Length <= 80 &&
        !value.Any(char.IsControl);

    public static bool CanIssueToken(SyncDevice? device, Guid clinicId, Guid staffId) =>
        device is not null &&
        device.ClinicId == clinicId &&
        device.StaffId == staffId &&
        device.RevokedAt is null;

    public static bool CanRevoke(SyncDevice? device, Guid clinicId, Guid actorId, bool clinicOwner) =>
        device is not null &&
        device.ClinicId == clinicId &&
        (clinicOwner || device.StaffId == actorId);
}

public static class PowerSyncEndpoints
{
    public static IEndpointRouteBuilder MapPowerSyncEndpoints(this IEndpointRouteBuilder api)
    {
        api.MapGet("/api/v1/sync/jwks", (HttpContext context, IServiceProvider services) =>
        {
            var signer = services.GetService<PowerSyncTokenService>();
            if (signer is null)
                return Results.StatusCode(StatusCodes.Status503ServiceUnavailable);
            context.Response.Headers["Cache-Control"] = "public, max-age=60";
            return Results.Ok(signer.PublicJwks());
        });

        api.MapPost("/api/v1/sync/devices", async (
            RegisterSyncDevice input, ClaimsPrincipal user, DentalDb db) =>
        {
            var clinicId = Security.Clinic(user);
            var staffId = Security.Actor(user);
            if (input.DeviceId == Guid.Empty || !SyncDeviceRules.ValidDeviceName(input.DeviceName))
                return Results.BadRequest(new { error = "invalid_sync_device" });

            // Device UUIDs are globally unique. The unfiltered lookup prevents a
            // cross-clinic duplicate from surfacing as a database exception.
            var existing = await db.SyncDevices.IgnoreQueryFilters()
                .SingleOrDefaultAsync(x => x.Id == input.DeviceId);
            if (existing is not null)
            {
                if (!SyncDeviceRules.CanIssueToken(existing, clinicId, staffId))
                    return Results.Conflict(new { error = "sync_device_unavailable" });

                existing.DeviceName = input.DeviceName!.Trim();
                existing.LastSeenAt = DateTimeOffset.UtcNow;
                await db.SaveChangesAsync();
                return Results.Ok(new { deviceId = existing.Id, registered = true, repeated = true });
            }

            var now = DateTimeOffset.UtcNow;
            var device = new SyncDevice
            {
                Id = input.DeviceId,
                ClinicId = clinicId,
                StaffId = staffId,
                DeviceName = input.DeviceName!.Trim(),
                CreatedAt = now,
                LastSeenAt = now
            };
            db.SyncDevices.Add(device);
            await db.SaveChangesAsync();
            return Results.Created("/api/v1/sync/devices/" + device.Id,
                new { deviceId = device.Id, registered = true, repeated = false });
        }).RequireAuthorization("sync");

        api.MapDelete("/api/v1/sync/devices/{deviceId:guid}", async (
            Guid deviceId, ClaimsPrincipal user, DentalDb db) =>
        {
            var clinicId = Security.Clinic(user);
            var actorId = Security.Actor(user);
            var device = await db.SyncDevices.FirstOrDefaultAsync(x => x.Id == deviceId);
            if (device is null)
                return Results.NotFound();

            if (!SyncDeviceRules.CanRevoke(device, clinicId, actorId, user.IsInRole(Roles.Owner)))
                return Results.Forbid();

            if (device.RevokedAt is null)
            {
                device.RevokedAt = DateTimeOffset.UtcNow;
                await db.SaveChangesAsync();
            }
            return Results.Ok(new { deviceId, revoked = true });
        }).RequireAuthorization("sync");

        api.MapPost("/api/v1/sync/token", async (
            SyncTokenRequest input, ClaimsPrincipal user, DentalDb db, IServiceProvider services) =>
        {
            var signer = services.GetService<PowerSyncTokenService>();
            if (signer is null)
                return Results.StatusCode(StatusCodes.Status503ServiceUnavailable);
            if (input.DeviceId == Guid.Empty)
                return Results.BadRequest(new { error = "invalid_sync_device" });

            var clinicId = Security.Clinic(user);
            var staffId = Security.Actor(user);
            var device = await db.SyncDevices.FirstOrDefaultAsync(x => x.Id == input.DeviceId);
            if (!SyncDeviceRules.CanIssueToken(device, clinicId, staffId))
                return Results.Forbid();

            device!.LastSeenAt = DateTimeOffset.UtcNow;
            await db.SaveChangesAsync();

            var token = signer.Issue(staffId, clinicId, device.Id,
                user.FindFirst(ClaimTypes.Role)?.Value ?? "");
            return Results.Ok(new
            {
                token,
                endpoint = signer.Endpoint,
                expiresInSeconds = PowerSyncTokenService.TokenLifetimeSeconds
            });
        }).RequireAuthorization("sync").RequireRateLimiting("sync-token");

        return api;
    }
}
