using System.IdentityModel.Tokens.Jwt;
using System.Security.Claims;
using System.Text;
using Microsoft.IdentityModel.Tokens;

namespace Dental.Api;

/// <summary>
/// Issues a short-lived, read-only token for PowerSync replication.
/// It is deliberately separate from the API access token and signing key.
/// </summary>
public static class PowerSyncTokenIssuer
{
    public const string Audience = "dental-powersync";
    public const string KeyId = "dental-powersync-v1";
    public const int LifetimeSeconds = 300;

    private static readonly HashSet<string> AllowedRoles =
    [
        Roles.Owner,
        Roles.Dentist,
        Roles.Assistant,
        Roles.Reception,
        Roles.Accountant
    ];

    public static string Issue(
        ClaimsPrincipal principal,
        IConfiguration configuration,
        DateTimeOffset? issuedAt = null,
        Guid? deviceId = null)
    {
        var actorId = Security.Actor(principal);
        var clinicId = Security.Clinic(principal);
        if (actorId == Guid.Empty || clinicId == Guid.Empty)
            throw new UnauthorizedAccessException("A clinic staff identity is required.");

        var role = principal.FindFirst(ClaimTypes.Role)?.Value
            ?? principal.FindFirst("role")?.Value;
        if (role is null || !AllowedRoles.Contains(role))
            throw new UnauthorizedAccessException("This identity cannot receive a clinic sync token.");

        var secret = configuration["DENTAL_POWERSYNC_JWT_SECRET"];
        if (string.IsNullOrEmpty(secret) || Encoding.UTF8.GetByteCount(secret) < 32)
            throw new InvalidOperationException(
                "DENTAL_POWERSYNC_JWT_SECRET must contain at least 32 UTF-8 bytes.");
        if (string.Equals(secret, configuration["DENTAL_JWT_SECRET"], StringComparison.Ordinal))
            throw new InvalidOperationException(
                "DENTAL_POWERSYNC_JWT_SECRET must differ from DENTAL_JWT_SECRET.");

        var now = (issuedAt ?? DateTimeOffset.UtcNow).ToUniversalTime();
        var expires = now.AddSeconds(LifetimeSeconds);

        if (deviceId == Guid.Empty)
            throw new UnauthorizedAccessException("A valid device ID is required.");

        var claims = new List<Claim>
        {
            new(JwtRegisteredClaimNames.Sub, actorId.ToString("D")),
            new("clinic_id", clinicId.ToString("D")),
            new("role", role),
            new(JwtRegisteredClaimNames.Jti, Guid.NewGuid().ToString("D")),
            new("scope", "clinic_sync:read")
        };
        if (deviceId.HasValue)
            claims.Add(new Claim("device_id", deviceId.Value.ToString("D")));

        var key = new SymmetricSecurityKey(Encoding.UTF8.GetBytes(secret))
        {
            KeyId = KeyId
        };
        var credentials = new SigningCredentials(key, SecurityAlgorithms.HmacSha256);

        // PowerSync requires sub, iat, exp and aud. Its auth.parameter()
        // function reads the signed JSON "parameters" object, not arbitrary
        // top-level custom claims such as clinic_id.
        var payload = new JwtPayload(
            issuer: "dental-mr",
            audience: Audience,
            claims: claims,
            notBefore: now.UtcDateTime,
            expires: expires.UtcDateTime,
            issuedAt: now.UtcDateTime);

        var parameters = new Dictionary<string, object>
        {
            ["clinic_id"] = clinicId.ToString("D"),
            ["role"] = role
        };
        if (deviceId.HasValue)
            parameters["device_id"] = deviceId.Value.ToString("D");
        payload["parameters"] = parameters;

        var token = new JwtSecurityToken(new JwtHeader(credentials), payload);
        return new JwtSecurityTokenHandler().WriteToken(token);
    }
}
