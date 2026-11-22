using System.Security.Cryptography;
using System.Text;

namespace Dental.Api;

/// <summary>
/// Signs transaction-local tenant and role settings. The API holds the 256-bit key;
/// PostgreSQL independently verifies the signature against its protected secret row.
/// </summary>
public static class RlsTenantContext
{
    private const int KeyBytes = 32;
    public const string TenantResolverRole = "tenant_resolver";

    private static byte[] ReadKey(IConfiguration config)
    {
        var encoded = config["DENTAL_RLS_HMAC_KEY"];
        if (string.IsNullOrWhiteSpace(encoded) || encoded.Length != KeyBytes * 2)
            throw new InvalidOperationException(
                "DENTAL_RLS_HMAC_KEY must be a 64-character hexadecimal 256-bit key.");

        try
        {
            var key = Convert.FromHexString(encoded);
            if (key.Length != KeyBytes)
            {
                CryptographicOperations.ZeroMemory(key);
                throw new InvalidOperationException(
                    "DENTAL_RLS_HMAC_KEY must be exactly 32 bytes.");
            }

            return key;
        }
        catch (FormatException exception)
        {
            throw new InvalidOperationException(
                "DENTAL_RLS_HMAC_KEY must contain hexadecimal characters only.",
                exception);
        }
    }

    public static void ValidateKey(IConfiguration config)
    {
        var key = ReadKey(config);
        CryptographicOperations.ZeroMemory(key);
    }

    public static string CreateSignature(
        Guid clinicId,
        string role,
        IConfiguration config)
    {
        if (string.IsNullOrWhiteSpace(role))
            throw new ArgumentException(
                "A role is required for RLS context.", nameof(role));

        if (!PowerSyncTokenService.CanSyncRole(role) && role != Roles.PlatformAdmin && role != TenantResolverRole)
            throw new UnauthorizedAccessException("Unknown roles cannot establish an RLS context.");

        // The all-zero GUID is the reserved platform tenant, not an invalid
        // clinic ID. It is valid only when paired with the platform-admin role.
        var isPlatformRole = string.Equals(
            role, Roles.PlatformAdmin, StringComparison.Ordinal);

        var isPlatformTenant = string.Equals(
            clinicId.ToString("D"),
            Security.PlatformTenantId,
            StringComparison.OrdinalIgnoreCase);

        if (isPlatformRole != isPlatformTenant)
            throw new UnauthorizedAccessException(
                "Platform-admin role and reserved platform tenant ID must be used together.");

        var key = ReadKey(config);
        try
        {
            var payload = Encoding.UTF8.GetBytes(
                clinicId.ToString("D") + "|" + role);
            var signature = HMACSHA256.HashData(key, payload);
            return Convert.ToHexString(signature).ToLowerInvariant();
        }
        finally
        {
            CryptographicOperations.ZeroMemory(key);
        }
    }
}
