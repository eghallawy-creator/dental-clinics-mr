using System.IdentityModel.Tokens.Jwt;
using System.Security.Claims;
using System.Security.Cryptography;
using Microsoft.IdentityModel.Tokens;

namespace Dental.Api;

/// <summary>
/// Issues short-lived, read-sync credentials with an asymmetric key.
/// The private key is mounted as a secret file and is never returned by the API.
/// </summary>
public sealed class PowerSyncTokenService
{
    public const int TokenLifetimeSeconds = 300;
    private readonly string _privateKeyPem;
    private readonly string _keyId;
    private readonly string _issuer;
    private readonly string _audience;

    public string Endpoint { get; }

    public static bool IsConfigured(IConfiguration configuration) =>
        !string.IsNullOrWhiteSpace(configuration["DENTAL_SYNC_RSA_PRIVATE_KEY_PATH"]);

    public PowerSyncTokenService(IConfiguration configuration)
    {
        var keyPath = configuration["DENTAL_SYNC_RSA_PRIVATE_KEY_PATH"];
        if (string.IsNullOrWhiteSpace(keyPath) || !File.Exists(keyPath))
            throw new InvalidOperationException("PowerSync signing key file is not configured");

        _privateKeyPem = File.ReadAllText(keyPath);
        _keyId = configuration["DENTAL_SYNC_KEY_ID"] ?? "";
        _issuer = configuration["DENTAL_SYNC_ISSUER"] ?? "dental-mr-sync";
        _audience = configuration["DENTAL_SYNC_AUDIENCE"] ?? "dental-powersync";
        Endpoint = ValidateEndpoint(
            configuration["DENTAL_POWERSYNC_ENDPOINT"],
            string.Equals(configuration["ASPNETCORE_ENVIRONMENT"], "Development", StringComparison.Ordinal));

        if (_keyId.Length is < 1 or > 64 ||
            _keyId.Any(c => !(char.IsAsciiLetterOrDigit(c) || c is '-' or '_' or '.')))
            throw new InvalidOperationException("PowerSync signing key ID is invalid");
        if (_issuer.Length is < 1 or > 200 || _audience.Length is < 1 or > 200 ||
            _issuer.Any(char.IsControl) || _audience.Any(char.IsControl))
            throw new InvalidOperationException("PowerSync issuer or audience is invalid");

        using var rsa = RSA.Create();
        try
        {
            rsa.ImportFromPem(_privateKeyPem);
        }
        catch (CryptographicException)
        {
            throw new InvalidOperationException("PowerSync RSA private key is invalid");
        }
        if (rsa.KeySize < 2048)
            throw new InvalidOperationException("PowerSync RSA key must be at least 2048 bits");
    }

    public string Issue(Guid staffId, Guid clinicId, Guid deviceId, string role, DateTimeOffset? now = null)
    {
        if (staffId == Guid.Empty || clinicId == Guid.Empty || deviceId == Guid.Empty ||
            !SyncDeviceRules.CanSyncRole(role))
            throw new ArgumentException("PowerSync token subject, clinic, device and an allowed staff role are required");

        using var rsa = RSA.Create();
        rsa.ImportFromPem(_privateKeyPem);
        var key = new RsaSecurityKey(rsa) { KeyId = _keyId };
        var credentials = new SigningCredentials(key, SecurityAlgorithms.RsaSha256);
        var issued = now ?? DateTimeOffset.UtcNow;
        var claims = new[]
        {
            new Claim(JwtRegisteredClaimNames.Sub, staffId.ToString("D")),
            new Claim("clinic_id", clinicId.ToString("D")),
            new Claim("device_id", deviceId.ToString("D")),
            new Claim("role", role),
            new Claim("scope", "sync"),
            new Claim(JwtRegisteredClaimNames.Iat, issued.ToUnixTimeSeconds().ToString(), ClaimValueTypes.Integer64),
            new Claim(JwtRegisteredClaimNames.Jti, Guid.NewGuid().ToString("D"))
        };
        var jwt = new JwtSecurityToken(
            issuer: _issuer,
            audience: _audience,
            claims: claims,
            notBefore: issued.UtcDateTime,
            expires: issued.AddSeconds(TokenLifetimeSeconds).UtcDateTime,
            signingCredentials: credentials);
        return new JwtSecurityTokenHandler().WriteToken(jwt);
    }

    /// <summary>Returns only the public RSA parameters required by a JWKS verifier.</summary>
    public object PublicJwks()
    {
        using var rsa = RSA.Create();
        rsa.ImportFromPem(_privateKeyPem);
        var parameters = rsa.ExportParameters(includePrivateParameters: false);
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
                    n = Base64UrlEncoder.Encode(parameters.Modulus!),
                    e = Base64UrlEncoder.Encode(parameters.Exponent!)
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
            throw new InvalidOperationException("PowerSync endpoint URL is invalid");

        var secure = uri.Scheme == Uri.UriSchemeHttps;
        var localDevelopment = development && uri.Scheme == Uri.UriSchemeHttp &&
            (uri.Host.Equals("localhost", StringComparison.OrdinalIgnoreCase) ||
             uri.Host == "127.0.0.1" || uri.Host == "::1");
        if (!secure && !localDevelopment)
            throw new InvalidOperationException("PowerSync endpoint must use HTTPS outside localhost development");
        return uri.ToString().TrimEnd('/');
    }
}
