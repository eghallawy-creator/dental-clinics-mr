using System.IdentityModel.Tokens.Jwt;
using System.Security.Claims;
using System.Security.Cryptography;
using Microsoft.IdentityModel.Tokens;

namespace Dental.Api;

/// <summary>
/// Issues short-lived, asymmetric, device-bound credentials for PowerSync
/// read replication. The private key is loaded from a secret file; only the
/// public RSA parameters are exposed through the JWKS endpoint.
/// </summary>
public sealed class PowerSyncTokenService
{
    public const int TokenLifetimeSeconds = 300;
    public const string ReadScope = "clinic_sync:read";

    private readonly string _privateKeyPem;
    private readonly string _keyId;
    public string Issuer { get; }
    public string Audience { get; }
    public string Endpoint { get; }

    public static bool IsConfigured(IConfiguration configuration) =>
        !string.IsNullOrWhiteSpace(configuration["DENTAL_SYNC_RSA_PRIVATE_KEY_PATH"]);

    public static bool CanSyncRole(string? role) =>
        role is Roles.Owner or Roles.Dentist or Roles.Assistant
            or Roles.Reception or Roles.Accountant;

    public PowerSyncTokenService(IConfiguration configuration)
    {
        var keyPath = configuration["DENTAL_SYNC_RSA_PRIVATE_KEY_PATH"];
        if (string.IsNullOrWhiteSpace(keyPath) || !File.Exists(keyPath))
            throw new InvalidOperationException("PowerSync signing key file is not configured.");

        if (!OperatingSystem.IsWindows())
        {
            UnixFileMode mode;
            try
            {
                mode = File.GetUnixFileMode(keyPath);
            }
            catch (Exception exception) when (exception is IOException or UnauthorizedAccessException or PlatformNotSupportedException)
            {
                throw new InvalidOperationException("PowerSync signing key permissions could not be verified.", exception);
            }

            const UnixFileMode groupOrOther =
                UnixFileMode.GroupRead | UnixFileMode.GroupWrite | UnixFileMode.GroupExecute |
                UnixFileMode.OtherRead | UnixFileMode.OtherWrite | UnixFileMode.OtherExecute;
            if ((mode & groupOrOther) != 0)
                throw new InvalidOperationException("PowerSync signing key must be readable only by its owner.");
        }

        _privateKeyPem = File.ReadAllText(keyPath);
        _keyId = configuration["DENTAL_SYNC_KEY_ID"] ?? string.Empty;
        Issuer = configuration["DENTAL_SYNC_ISSUER"] ?? "dental-mr-sync";
        Audience = configuration["DENTAL_SYNC_AUDIENCE"] ?? "dental-powersync";
        Endpoint = ValidateEndpoint(
            configuration["DENTAL_POWERSYNC_ENDPOINT"],
            string.Equals(configuration["ASPNETCORE_ENVIRONMENT"], "Development", StringComparison.Ordinal));

        if (_keyId.Length is < 1 or > 64 ||
            _keyId.Any(c => !(char.IsAsciiLetterOrDigit(c) || c is '-' or '_' or '.')))
            throw new InvalidOperationException("PowerSync signing key ID is invalid.");

        if (Issuer.Length is < 1 or > 200 || Audience.Length is < 1 or > 200 ||
            Issuer.Any(char.IsControl) || Audience.Any(char.IsControl))
            throw new InvalidOperationException("PowerSync issuer or audience is invalid.");

        using var rsa = RSA.Create();
        try
        {
            rsa.ImportFromPem(_privateKeyPem);
        }
        catch (CryptographicException exception)
        {
            throw new InvalidOperationException("PowerSync RSA private key is invalid.", exception);
        }

        if (rsa.KeySize < 2048)
            throw new InvalidOperationException("PowerSync RSA key must be at least 2048 bits.");
    }

    public string Issue(
        Guid staffId,
        Guid clinicId,
        Guid deviceId,
        string role,
        DateTimeOffset? now = null)
    {
        if (staffId == Guid.Empty || clinicId == Guid.Empty || deviceId == Guid.Empty ||
            !CanSyncRole(role))
            throw new UnauthorizedAccessException(
                "A clinic staff identity, active device and permitted role are required.");

        using var rsa = RSA.Create();
        rsa.ImportFromPem(_privateKeyPem);
        var signingKey = new RsaSecurityKey(rsa) { KeyId = _keyId };
        var credentials = new SigningCredentials(signingKey, SecurityAlgorithms.RsaSha256);
        var issued = now ?? DateTimeOffset.UtcNow;
        var parameters = new Dictionary<string, string>(StringComparer.Ordinal)
        {
            ["clinic_id"] = clinicId.ToString("D"),
            ["device_id"] = deviceId.ToString("D"),
            ["role"] = role,
            ["scope"] = ReadScope
        };

        var claims = new[]
        {
            new Claim(JwtRegisteredClaimNames.Sub, staffId.ToString("D")),
            new Claim("clinic_id", clinicId.ToString("D")),
            new Claim("device_id", deviceId.ToString("D")),
            new Claim("role", role),
            new Claim("scope", ReadScope),
            new Claim(JwtRegisteredClaimNames.Jti, Guid.NewGuid().ToString("D"))
        };

        var payload = new JwtPayload(
            Issuer,
            Audience,
            claims,
            issued.UtcDateTime,
            issued.AddSeconds(TokenLifetimeSeconds).UtcDateTime,
            issued.UtcDateTime);
        // PowerSync Sync Streams read auth.parameter() from this signed object.
        payload["parameters"] = parameters;

        var token = new JwtSecurityToken(new JwtHeader(credentials), payload);
        return new JwtSecurityTokenHandler().WriteToken(token);
    }

    /// <summary>Returns the active signing key's public parameters only.</summary>
    public object PublicJwks()
    {
        using var rsa = RSA.Create();
        rsa.ImportFromPem(_privateKeyPem);
        var publicParameters = rsa.ExportParameters(includePrivateParameters: false);
        return new
        {
            keys = new[]
            {
                new
                {
                    kty = "RSA",
                    use = "sig",
                    kid = _keyId,
                    alg = SecurityAlgorithms.RsaSha256,
                    n = Base64UrlEncoder.Encode(publicParameters.Modulus!),
                    e = Base64UrlEncoder.Encode(publicParameters.Exponent!)
                }
            }
        };
    }

    private static string ValidateEndpoint(string? value, bool development)
    {
        if (!Uri.TryCreate(value, UriKind.Absolute, out var uri) ||
            !uri.IsWellFormedOriginalString() ||
            !string.IsNullOrEmpty(uri.UserInfo) ||
            !string.IsNullOrEmpty(uri.Query) ||
            !string.IsNullOrEmpty(uri.Fragment))
            throw new InvalidOperationException("PowerSync endpoint URL is invalid.");

        var secure = uri.Scheme == Uri.UriSchemeHttps;
        var localDevelopment = development && uri.Scheme == Uri.UriSchemeHttp &&
            (uri.Host.Equals("localhost", StringComparison.OrdinalIgnoreCase) ||
             uri.Host == "127.0.0.1" || uri.Host == "::1");
        if (!secure && !localDevelopment)
            throw new InvalidOperationException(
                "PowerSync endpoint must use HTTPS outside localhost development.");

        return uri.ToString().TrimEnd('/');
    }
}
