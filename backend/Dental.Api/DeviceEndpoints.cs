using System.Data;
using System.IdentityModel.Tokens.Jwt;
using System.Security.Claims;
using System.Security.Cryptography;
using System.Text;
using Dental.Api;
using Microsoft.EntityFrameworkCore;
using Microsoft.IdentityModel.Tokens;

namespace Dental.Api;

public sealed record DeviceRegistrationRequest(
    Guid DeviceId,
    string DeviceName,
    string DeviceSecret);

public sealed record OfflineLeaseRequest(
    Guid DeviceId,
    long IssuedAt,
    string Nonce,
    string Proof);

/// <summary>
/// Trusted device registration, bounded offline authorization and owner revocation.
/// The per-device proof secret is encrypted at rest and never returned by the API.
/// </summary>
public static class DeviceEndpoints
{
    public const int OfflineLeaseLifetimeSeconds = 12 * 60 * 60;
    private const int MaxActiveDevicesPerUser = 5;
    private const int ProofClockSkewSeconds = 120;

    private static string? Role(ClaimsPrincipal principal) =>
        principal.FindFirst(ClaimTypes.Role)?.Value ??
        principal.FindFirst("role")?.Value;

    internal static bool IsSecureTransport(HttpContext context)
    {
        if (context.Request.IsHttps) return true;
        var host = context.Request.Host.Host;
        return context.RequestServices.GetRequiredService<IWebHostEnvironment>().IsDevelopment() &&
            (host == "localhost" || host == "127.0.0.1" || host == "::1");
    }

    private static string ProofMessage(
        Guid clinicId,
        Guid actorId,
        Guid deviceId,
        long issuedAt,
        string nonce) =>
        $"dental-offline-lease-request-v1\n{clinicId:D}\n{actorId:D}\n{deviceId:D}\n{issuedAt}\n{nonce}";

    public static IEndpointRouteBuilder MapDeviceEndpoints(
        this IEndpointRouteBuilder routes)
    {
        routes.MapPost("/devices/register", async (
            DeviceRegistrationRequest input,
            HttpContext context,
            ClaimsPrincipal user,
            DentalDb db,
            IConfiguration configuration) =>
        {
            if (!IsSecureTransport(context))
                return Results.BadRequest(new { error = "device_registration_requires_https" });

            if (input.DeviceId == Guid.Empty ||
                string.IsNullOrWhiteSpace(input.DeviceName) ||
                input.DeviceName.Trim().Length > 100 ||
                string.IsNullOrWhiteSpace(input.DeviceSecret) || input.DeviceSecret.Length > 64)
                return Results.BadRequest(new { error = "invalid_device_registration" });

            byte[] deviceSecret;
            try
            {
                deviceSecret = Base64UrlEncoder.DecodeBytes(input.DeviceSecret);
            }
            catch (Exception exception) when (exception is FormatException or ArgumentException)
            {
                return Results.BadRequest(new { error = "invalid_device_secret" });
            }
            if (deviceSecret.Length != 32)
            {
                CryptographicOperations.ZeroMemory(deviceSecret);
                return Results.BadRequest(new { error = "invalid_device_secret" });
            }

            var actorId = Security.Actor(user);
            var clinicId = Security.Clinic(user);
            var clinic = clinicId.ToString("D");
            var existing = await db.TrustedDevices.FirstOrDefaultAsync(x =>
                x.TenantId == clinic && x.DeviceId == input.DeviceId);

            if (existing != null)
            {
                if (!existing.Active || existing.UserId != actorId)
                {
                    CryptographicOperations.ZeroMemory(deviceSecret);
                    return Results.Conflict(new { error = "device_id_reserved_or_revoked" });
                }

                byte[] stored;
                try
                {
                    stored = DeviceSecretProtector.Unprotect(existing, configuration);
                }
                catch (InvalidOperationException)
                {
                    CryptographicOperations.ZeroMemory(deviceSecret);
                    return Results.Problem(
                        title: "Device key protection is unavailable",
                        statusCode: StatusCodes.Status503ServiceUnavailable);
                }

                var matches = CryptographicOperations.FixedTimeEquals(stored, deviceSecret);
                CryptographicOperations.ZeroMemory(stored);
                CryptographicOperations.ZeroMemory(deviceSecret);
                if (!matches)
                    return Results.Conflict(new { error = "device_secret_mismatch" });

                existing.DeviceName = input.DeviceName.Trim();
                existing.LastSeenAt = DateTimeOffset.UtcNow;
                existing.Version++;
                Security.Audit(db, user, "device.registration.refreshed", "device", existing.Id);
                await db.SaveChangesAsync();
                return Results.Ok(new
                {
                    existing.DeviceId,
                    existing.DeviceName,
                    existing.Active,
                    existing.CreatedAt
                });
            }

            var activeDevices = await db.TrustedDevices.CountAsync(x =>
                x.TenantId == clinic && x.UserId == actorId && x.Active);
            if (activeDevices >= MaxActiveDevicesPerUser)
            {
                CryptographicOperations.ZeroMemory(deviceSecret);
                return Results.Conflict(new { error = "active_device_limit_reached" });
            }

            ProtectedDeviceSecret protectedSecret;
            try
            {
                protectedSecret = DeviceSecretProtector.Protect(
                    deviceSecret, clinicId, input.DeviceId, configuration);
            }
            catch (InvalidOperationException)
            {
                CryptographicOperations.ZeroMemory(deviceSecret);
                return Results.Problem(
                    title: "Device key protection is not configured",
                    statusCode: StatusCodes.Status503ServiceUnavailable);
            }
            finally
            {
                CryptographicOperations.ZeroMemory(deviceSecret);
            }

            var device = new TrustedDevice
            {
                ClinicId = clinicId,
                UserId = actorId,
                DeviceId = input.DeviceId,
                DeviceName = input.DeviceName.Trim(),
                SecretKeyVersion = protectedSecret.KeyVersion,
                SecretNonce = protectedSecret.Nonce,
                SecretCiphertext = protectedSecret.Ciphertext,
                SecretTag = protectedSecret.Tag,
                Active = true,
                CreatedAt = DateTimeOffset.UtcNow,
                LastSeenAt = DateTimeOffset.UtcNow
            };
            db.TrustedDevices.Add(device);
            Security.Audit(db, user, "device.registered", "device", device.Id);
            await db.SaveChangesAsync();

            return Results.Created("/api/v1/devices", new
            {
                device.DeviceId,
                device.DeviceName,
                device.Active,
                device.CreatedAt
            });
        }).RequireAuthorization("clinic_staff")
          .WithMetadata(new TenantTransactionMetadata(IsolationLevel.Serializable));

        routes.MapPost("/devices/offline-lease", async (
            OfflineLeaseRequest input,
            HttpContext context,
            ClaimsPrincipal user,
            DentalDb db,
            IConfiguration configuration) =>
        {
            if (!IsSecureTransport(context))
                return Results.BadRequest(new { error = "offline_lease_requires_https" });

            if (input.DeviceId == Guid.Empty || string.IsNullOrWhiteSpace(input.Nonce) ||
                string.IsNullOrWhiteSpace(input.Proof))
                return Results.BadRequest(new { error = "invalid_offline_lease_request" });

            var now = DateTimeOffset.UtcNow;
            var nowSeconds = now.ToUnixTimeSeconds();
            if (input.IssuedAt < nowSeconds - ProofClockSkewSeconds ||
                input.IssuedAt > nowSeconds + ProofClockSkewSeconds)
                return Results.BadRequest(new { error = "offline_lease_proof_timestamp_invalid" });

            byte[] nonce;
            byte[] suppliedProof;
            try
            {
                nonce = Base64UrlEncoder.DecodeBytes(input.Nonce);
                suppliedProof = Base64UrlEncoder.DecodeBytes(input.Proof);
            }
            catch (Exception exception) when (exception is FormatException or ArgumentException)
            {
                return Results.BadRequest(new { error = "invalid_offline_lease_proof" });
            }
            if (nonce.Length is < 16 or > 32 || suppliedProof.Length != 32)
            {
                CryptographicOperations.ZeroMemory(nonce);
                CryptographicOperations.ZeroMemory(suppliedProof);
                return Results.BadRequest(new { error = "invalid_offline_lease_proof" });
            }

            var actorId = Security.Actor(user);
            var clinicId = Security.Clinic(user);
            var clinic = clinicId.ToString("D");
            var device = await db.TrustedDevices.FirstOrDefaultAsync(x =>
                x.TenantId == clinic && x.DeviceId == input.DeviceId &&
                x.UserId == actorId && x.Active);
            if (device == null)
            {
                CryptographicOperations.ZeroMemory(nonce);
                CryptographicOperations.ZeroMemory(suppliedProof);
                return Results.Json(new { error = "device_not_active" }, statusCode: StatusCodes.Status403Forbidden);
            }
            // A proof timestamp can be consumed only once. Monotonic versioning
            // prevents two concurrent requests from both receiving a lease.
            if (input.IssuedAt <= device.LastLeaseIssuedAtUnixSeconds)
            {
                CryptographicOperations.ZeroMemory(nonce);
                CryptographicOperations.ZeroMemory(suppliedProof);
                return Results.Conflict(new { error = "offline_lease_proof_already_consumed" });
            }

            byte[] deviceSecret;
            try
            {
                deviceSecret = DeviceSecretProtector.Unprotect(device, configuration);
            }
            catch (InvalidOperationException)
            {
                CryptographicOperations.ZeroMemory(nonce);
                CryptographicOperations.ZeroMemory(suppliedProof);
                return Results.Problem(
                    title: "Device key protection is unavailable",
                    statusCode: StatusCodes.Status503ServiceUnavailable);
            }

            var message = Encoding.UTF8.GetBytes(ProofMessage(
                clinicId, actorId, input.DeviceId, input.IssuedAt, input.Nonce));
            var expectedProof = HMACSHA256.HashData(deviceSecret, message);
            var validProof = CryptographicOperations.FixedTimeEquals(
                expectedProof, suppliedProof);
            CryptographicOperations.ZeroMemory(message);
            CryptographicOperations.ZeroMemory(expectedProof);
            CryptographicOperations.ZeroMemory(suppliedProof);
            CryptographicOperations.ZeroMemory(nonce);
            if (!validProof)
            {
                CryptographicOperations.ZeroMemory(deviceSecret);
                return Results.Json(new { error = "invalid_device_proof" }, statusCode: StatusCodes.Status403Forbidden);
            }

            var role = Role(user);
            if (string.IsNullOrWhiteSpace(role))
            {
                CryptographicOperations.ZeroMemory(deviceSecret);
                return Results.Json(new { error = "staff_role_invalid" }, statusCode: StatusCodes.Status403Forbidden);
            }

            var expires = now.AddSeconds(OfflineLeaseLifetimeSeconds);
            var claims = new[]
            {
                new Claim(JwtRegisteredClaimNames.Sub, actorId.ToString("D")),
                new Claim("clinic_id", clinicId.ToString("D")),
                new Claim("device_id", input.DeviceId.ToString("D")),
                new Claim("role", role),
                new Claim("scope", "clinical_offline:read"),
                new Claim("offline_write", role is Roles.Owner or Roles.Dentist or Roles.Reception
                    ? "patients" : "none"),
                new Claim(JwtRegisteredClaimNames.Jti, Guid.NewGuid().ToString("D"))
            };
            var key = new SymmetricSecurityKey(deviceSecret)
            {
                KeyId = input.DeviceId.ToString("D")
            };
            var signing = new SigningCredentials(key, SecurityAlgorithms.HmacSha256);
            var payload = new JwtPayload(
                issuer: "dental-mr-offline",
                audience: "dental-offline",
                claims: claims,
                notBefore: now.UtcDateTime,
                expires: expires.UtcDateTime,
                issuedAt: now.UtcDateTime);
            var token = new JwtSecurityToken(new JwtHeader(signing), payload);
            var serialized = new JwtSecurityTokenHandler().WriteToken(token);
            CryptographicOperations.ZeroMemory(deviceSecret);

            device.LastSeenAt = now;
            device.LastLeaseIssuedAtUnixSeconds = input.IssuedAt;
            device.Version++;
            Security.Audit(db, user, "offline_lease.issued", "device", device.Id);
            try
            {
                await db.SaveChangesAsync();
            }
            catch (DbUpdateConcurrencyException)
            {
                return Results.Conflict(new { error = "offline_lease_proof_already_consumed" });
            }

            context.Response.Headers.CacheControl = "no-store, no-cache, max-age=0";
            context.Response.Headers.Pragma = "no-cache";
            return Results.Ok(new
            {
                leaseToken = serialized,
                deviceId = device.DeviceId,
                issuedAt = now,
                expiresAt = expires,
                expiresInSeconds = OfflineLeaseLifetimeSeconds
            });
        }).RequireAuthorization("clinic_staff")
          .WithMetadata(new TenantTransactionMetadata(IsolationLevel.Serializable));

        routes.MapGet("/devices", async (
            ClaimsPrincipal user,
            DentalDb db,
            HttpContext context) =>
        {
            if (!IsSecureTransport(context))
                return Results.BadRequest(new { error = "device_registry_requires_https" });

            var clinic = Security.Clinic(user).ToString("D");
            var devices = await db.TrustedDevices.AsNoTracking()
                .Where(x => x.TenantId == clinic)
                .OrderByDescending(x => x.LastSeenAt)
                .Select(x => new
                {
                    x.DeviceId,
                    x.UserId,
                    x.DeviceName,
                    x.Active,
                    x.CreatedAt,
                    x.LastSeenAt,
                    x.RevokedAt
                }).ToListAsync();
            context.Response.Headers.CacheControl = "no-store, no-cache, max-age=0";
            context.Response.Headers.Pragma = "no-cache";
            return Results.Ok(devices);
        }).RequireAuthorization("clinic_owner");

        routes.MapPost("/devices/{deviceId:guid}/revoke", async (
            Guid deviceId,
            ClaimsPrincipal user,
            DentalDb db,
            HttpContext context) =>
        {
            if (!IsSecureTransport(context))
                return Results.BadRequest(new { error = "device_revocation_requires_https" });
            if (deviceId == Guid.Empty) return Results.BadRequest();
            var clinic = Security.Clinic(user).ToString("D");
            var device = await db.TrustedDevices.FirstOrDefaultAsync(x =>
                x.TenantId == clinic && x.DeviceId == deviceId);
            if (device == null) return Results.NotFound();
            if (!device.Active)
            {
                context.Response.Headers.CacheControl = "no-store, no-cache, max-age=0";
                context.Response.Headers.Pragma = "no-cache";
                return Results.Ok(new { device.DeviceId, device.Active, repeated = true });
            }

            device.Active = false;
            device.RevokedAt = DateTimeOffset.UtcNow;
            device.Version++;
            Security.Audit(db, user, "device.revoked", "device", device.Id);
            await db.SaveChangesAsync();
            context.Response.Headers.CacheControl = "no-store, no-cache, max-age=0";
            context.Response.Headers.Pragma = "no-cache";
            return Results.Ok(new { device.DeviceId, device.Active, repeated = false });
        }).RequireAuthorization("clinic_owner");

        return routes;
    }
}
