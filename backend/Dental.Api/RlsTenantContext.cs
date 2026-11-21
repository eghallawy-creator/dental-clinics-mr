using System.Security.Cryptography;
using System.Text;

namespace Dental.Api;

/// <summary>
/// Signs the transaction-local tenant and role settings. A database client with only
/// dental_app credentials can change custom GUCs, but cannot forge a different tenant
/// context without the separate 256-bit key held by the API secret store.
/// </summary>
public static class RlsTenantContext
{
    private const int KeyBytes = 32;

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
                throw new InvalidOperationException("DENTAL_RLS_HMAC_KEY must be exactly 32 bytes.");
            return key;
        }
        catch (FormatException exception)
        {
            throw new InvalidOperationException("DENTAL_RLS_HMAC_KEY must contain hexadecimal characters only.", exception);
        }
    }

    public static void ValidateKey(IConfiguration config) => _ = ReadKey(config);

    public static string CreateSignature(Guid clinicId, string role, IConfiguration config)
    {
        if (string.IsNullOrWhiteSpace(role))
            throw new ArgumentException("A role is required for RLS context.", nameof(role));

        var payload = Encoding.UTF8.GetBytes(clinicId.ToString("D") + "|" + role);
        var signature = HMACSHA256.HashData(ReadKey(config), payload);
        return Convert.ToHexString(signature).ToLowerInvariant();
    }
}
