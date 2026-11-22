using System.Security.Claims;
using Microsoft.EntityFrameworkCore;
using Npgsql;

namespace Dental.Api;

public sealed record RegisterSyncDevice(Guid DeviceId, string? DeviceName);
public sealed record SyncTokenRequest(Guid DeviceId);

public static class SyncDeviceRules
{
    public static bool ValidDeviceName(string? value) =>
        !string.IsNullOrWhiteSpace(value) &&
        value.Trim().Length <= 80 &&
        !value.Any(char.IsControl);

    public static bool CanSyncRole(string? role) =>
        role is Roles.Owner or Roles.Dentist or Roles.Assistant or Roles.Reception or Roles.Accountant;

    public static bool CanIssueToken(SyncDevice? device, Guid clinicId, Guid staffId) =>
        device is not null &&
        device.ClinicId == clinicId &&
        device.StaffId == staffId &&
        device.RevokedAt is null;

    public static bool CanRevoke(SyncDevice? device, Guid clinicId, Guid actorId, bool clinicOwner) =>
        device is not null &&
        device.ClinicId == clinicId &&
        (clinicOwner || device.StaffId == actorId);

    public static bool CanView(SyncDevice? device, Guid clinicId, Guid actorId, bool clinicOwner) =>
        device is not null &&
        device.ClinicId == clinicId &&
        (clinicOwner || device.StaffId == actorId);
}

public static class PowerSyncEndpoints
{
    private static async Task<StaffUser?> FindActiveSyncStaff(
        DentalDb db, Guid clinicId, Guid staffId)
    {
        var staff = await db.Staff.AsNoTracking()
            .FirstOrDefaultAsync(x => x.Id == staffId);
        if (staff is null || !staff.Active || staff.ClinicId != clinicId ||
            !SyncDeviceRules.CanSyncRole(staff.Role))
            return null;

        var clinic = await db.Clinics.AsNoTracking()
            .FirstOrDefaultAsync(x => x.Id == clinicId);
        return clinic is not null && clinic.Status == ClinicStatuses.Active
            ? staff
            : null;
    }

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

        api.MapGet("/api/v1/sync/devices", async (ClaimsPrincipal user, DentalDb db) =>
        {
            var clinicId = Security.Clinic(user);
            var actorId = Security.Actor(user);
            var query = db.SyncDevices.AsNoTracking()
                .Where(x => x.TenantId == clinicId.ToString("D"));
            if (!user.IsInRole(Roles.Owner))
                query = query.Where(x => x.StaffId == actorId);
            return Results.Ok(await query.OrderByDescending(x => x.LastSeenAt)
                .Select(x => new
                {
                    deviceId = x.Id,
                    x.StaffId,
                    x.DeviceName,
                    x.CreatedAt,
                    x.LastSeenAt,
                    x.RevokedAt
                }).Take(100).ToListAsync());
        }).RequireAuthorization("sync");

        api.MapGet("/api/v1/sync/devices/{deviceId:guid}", async (
            Guid deviceId, ClaimsPrincipal user, DentalDb db) =>
        {
            var clinicId = Security.Clinic(user);
            var actorId = Security.Actor(user);
            var device = await db.SyncDevices.AsNoTracking()
                .FirstOrDefaultAsync(x => x.Id == deviceId && x.TenantId == clinicId.ToString("D"));
            if (!SyncDeviceRules.CanView(device, clinicId, actorId, user.IsInRole(Roles.Owner)))
                return Results.NotFound();
            return Results.Ok(new
            {
                deviceId = device!.Id,
                device.StaffId,
                device.DeviceName,
                device.CreatedAt,
                device.LastSeenAt,
                device.RevokedAt
            });
        }).RequireAuthorization("sync");

        api.MapPost("/api/v1/sync/devices", async (
            RegisterSyncDevice input, ClaimsPrincipal user, DentalDb db) =>
        {
            var clinicId = Security.Clinic(user);
            var staffId = Security.Actor(user);
            if (input.DeviceId == Guid.Empty || !SyncDeviceRules.ValidDeviceName(input.DeviceName))
                return Results.BadRequest(new { error = "invalid_sync_device" });
            if (await FindActiveSyncStaff(db, clinicId, staffId) is null)
                return Results.Forbid();

            // Keep every lookup tenant-filtered. The global primary key prevents
            // a device UUID from being claimed by another clinic; its unique
            // violation is converted to a generic conflict below without reading
            // the other clinic's device row.
            var existing = await db.SyncDevices
                .SingleOrDefaultAsync(x => x.Id == input.DeviceId && x.TenantId == clinicId.ToString("D"));
            if (existing is not null)
            {
                if (!SyncDeviceRules.CanIssueToken(existing, clinicId, staffId))
                    return Results.Conflict(new { error = "sync_device_unavailable" });

                existing.DeviceName = input.DeviceName!.Trim();
                existing.LastSeenAt = DateTimeOffset.UtcNow;
                Security.Audit(db, user, "sync_device.confirmed", "sync_device", existing.Id);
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
            Security.Audit(db, user, "sync_device.registered", "sync_device", device.Id);
            try
            {
                await db.SaveChangesAsync();
            }
            catch (DbUpdateException exception) when (
                exception.InnerException is PostgresException postgres &&
                postgres.SqlState == PostgresErrorCodes.UniqueViolation)
            {
                return Results.Conflict(new { error = "sync_device_unavailable" });
            }
            return Results.Created("/api/v1/sync/devices/" + device.Id,
                new { deviceId = device.Id, registered = true, repeated = false });
        }).RequireAuthorization("sync").RequireRateLimiting("sync-token");

        api.MapDelete("/api/v1/sync/devices/{deviceId:guid}", async (
            Guid deviceId, ClaimsPrincipal user, DentalDb db) =>
        {
            var clinicId = Security.Clinic(user);
            var actorId = Security.Actor(user);
            var device = await db.SyncDevices.FirstOrDefaultAsync(x => x.Id == deviceId && x.TenantId == clinicId.ToString("D"));
            if (device is null)
                return Results.NotFound();

            if (!SyncDeviceRules.CanRevoke(device, clinicId, actorId, user.IsInRole(Roles.Owner)))
                return Results.Forbid();

            if (device.RevokedAt is null)
            {
                device.RevokedAt = DateTimeOffset.UtcNow;
                Security.Audit(db, user, "sync_device.revoked", "sync_device", device.Id);
                await db.SaveChangesAsync();
            }
            return Results.Ok(new { deviceId, revoked = true });
        }).RequireAuthorization("sync");

        api.MapPost("/api/v1/sync/token", async (
            SyncTokenRequest input, ClaimsPrincipal user, DentalDb db,
            IServiceProvider services, HttpContext context) =>
        {
            var signer = services.GetService<PowerSyncTokenService>();
            if (signer is null)
                return Results.StatusCode(StatusCodes.Status503ServiceUnavailable);
            if (input.DeviceId == Guid.Empty)
                return Results.BadRequest(new { error = "invalid_sync_device" });

            var clinicId = Security.Clinic(user);
            var staffId = Security.Actor(user);
            var activeStaff = await FindActiveSyncStaff(db, clinicId, staffId);
            if (activeStaff is null)
                return Results.Forbid();

            var device = await db.SyncDevices.FirstOrDefaultAsync(x => x.Id == input.DeviceId && x.TenantId == clinicId.ToString("D"));
            if (!SyncDeviceRules.CanIssueToken(device, clinicId, staffId))
                return Results.Forbid();

            device!.LastSeenAt = DateTimeOffset.UtcNow;
            await db.SaveChangesAsync();

            // Use the current database role, not a potentially stale access-token role claim.
            var token = signer.Issue(staffId, clinicId, device.Id, activeStaff.Role);
            // Sync credentials are bearer secrets: intermediaries and clients must not cache them.
            context.Response.Headers["Cache-Control"] = "no-store, no-cache, max-age=0";
            context.Response.Headers["Pragma"] = "no-cache";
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
