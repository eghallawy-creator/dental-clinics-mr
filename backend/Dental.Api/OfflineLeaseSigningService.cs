using System.IdentityModel.Tokens.Jwt;
using System.Security.Claims;
using System.Security.Cryptography;
using Microsoft.IdentityModel.Tokens;

namespace Dental.Api;

/// <summary>
/// A device proof key authenticates a renewal request; it must never sign the
/// authorization response because the device itself knows that proof key.
/// Offline clients pin this signer's public RSA JWK through trusted provisioning.
/// </summary>
public sealed class OfflineLeaseSigningService
{
    public const string Issuer = "dental-mr-offline";
    public const string Audience = "dental-offline";
    private readonly string _privateKeyPem;
    public string KeyId { get; }

    public static bool IsConfigured(IConfiguration config) =>
        !string.IsNullOrWhiteSpace(config["DENTAL_OFFLINE_LEASE_RSA_PRIVATE_KEY_PATH"]);

    public OfflineLeaseSigningService(IConfiguration config)
    {
        var path = config["DENTAL_OFFLINE_LEASE_RSA_PRIVATE_KEY_PATH"];
        if (string.IsNullOrWhiteSpace(path) || !File.Exists(path))
            throw new InvalidOperationException("Offline lease private key file is not configured or missing.");
        if (!OperatingSystem.IsWindows())
        {
            var mode = File.GetUnixFileMode(path);
            var prohibited = UnixFileMode.GroupRead | UnixFileMode.GroupWrite | UnixFileMode.GroupExecute |
                UnixFileMode.OtherRead | UnixFileMode.OtherWrite | UnixFileMode.OtherExecute;
            if ((mode & prohibited) != 0)
                throw new InvalidOperationException("Offline lease private key must be accessible by its owner only.");
        }
        KeyId = config["DENTAL_OFFLINE_LEASE_KEY_ID"] ?? "";
        if (KeyId.Length is < 1 or > 64 || KeyId.Any(c => !(char.IsAsciiLetterOrDigit(c) || c is '-' or '_' or '.')))
            throw new InvalidOperationException("Offline lease key ID is invalid.");
        _privateKeyPem = File.ReadAllText(path);
        using var rsa = RSA.Create();
        try
        {
            rsa.ImportFromPem(_privateKeyPem);
            if (rsa.KeySize < 2048 || rsa.ExportParameters(true).D is null)
                throw new InvalidOperationException("Offline lease signing requires a private RSA key of at least 2048 bits.");
        }
        catch (Exception exception) when (exception is CryptographicException or ArgumentException)
        {
            throw new InvalidOperationException("Offline lease private RSA key is invalid.", exception);
        }
    }

    public string Issue(Guid actorId, Guid clinicId, Guid deviceId, string role, DateTimeOffset now)
    {
        if (actorId == Guid.Empty || clinicId == Guid.Empty || deviceId == Guid.Empty ||
            !PowerSyncTokenService.CanSyncRole(role))
            throw new UnauthorizedAccessException("Active clinic staff and registered device are required.");
        using var rsa = RSA.Create();
        rsa.ImportFromPem(_privateKeyPem);
        var credentials = new SigningCredentials(new RsaSecurityKey(rsa) { KeyId = KeyId }, SecurityAlgorithms.RsaSha256);
        var claims = new[]
        {
            new Claim(JwtRegisteredClaimNames.Sub, actorId.ToString("D")),
            new Claim("clinic_id", clinicId.ToString("D")),
            new Claim("device_id", deviceId.ToString("D")),
            new Claim("role", role),
            new Claim("scope", "clinical_offline:read"),
            new Claim("offline_write", role is Roles.Owner or Roles.Dentist
                ? "patients_visits"
                : role == Roles.Reception ? "patients" : "none"),
            new Claim(JwtRegisteredClaimNames.Jti, Guid.NewGuid().ToString("D"))
        };
        var payload = new JwtPayload(Issuer, Audience, claims, now.UtcDateTime,
            now.AddSeconds(DeviceEndpoints.OfflineLeaseLifetimeSeconds).UtcDateTime, now.UtcDateTime);
        return new JwtSecurityTokenHandler().WriteToken(new JwtSecurityToken(new JwtHeader(credentials), payload));
    }

    public object PublicJwk()
    {
        using var rsa = RSA.Create();
        rsa.ImportFromPem(_privateKeyPem);
        var parameters = rsa.ExportParameters(false);
        return new
        {
            kty = "RSA", use = "sig", alg = "RS256", kid = KeyId,
            n = Base64UrlEncoder.Encode(parameters.Modulus!),
            e = Base64UrlEncoder.Encode(parameters.Exponent!)
        };
    }
}
