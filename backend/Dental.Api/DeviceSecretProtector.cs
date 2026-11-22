using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using Microsoft.IdentityModel.Tokens;

namespace Dental.Api;

public sealed record ProtectedDeviceSecret(
    byte[] Nonce,
    byte[] Ciphertext,
    byte[] Tag,
    string KeyVersion);

/// <summary>
/// Encrypts device proof keys at rest. The application master key is supplied
/// through the secret store and must be different from every JWT signing key.
/// </summary>
public static class DeviceSecretProtector
{
    public const string CurrentKeyVersion = "v1";
    private const int KeyLength = 32;
    private const int NonceLength = 12;
    private const int TagLength = 16;

    public static void ValidateKey(IConfiguration configuration)
    {
        var key = EncryptionKey(configuration);
        CryptographicOperations.ZeroMemory(key);
    }

    private static string ActiveVersion(IConfiguration configuration) =>
        configuration["DENTAL_DEVICE_SECRET_ENCRYPTION_ACTIVE_VERSION"] ?? CurrentKeyVersion;

    private static byte[] EncryptionKey(IConfiguration configuration, string? version = null)
    {
        version ??= ActiveVersion(configuration);
        if (!Regex.IsMatch(version, "^v[1-9][0-9]{0,14}$"))
            throw new InvalidOperationException("Device secret key version is invalid.");
        var encoded = configuration[$"DENTAL_DEVICE_SECRET_ENCRYPTION_KEYS:{version}"];
        // Preserve v1 envelopes during staged rotation from the original config.
        if (version == CurrentKeyVersion && string.IsNullOrWhiteSpace(encoded))
            encoded = configuration["DENTAL_DEVICE_SECRET_ENCRYPTION_KEY"];
        if (string.IsNullOrWhiteSpace(encoded))
            throw new InvalidOperationException("Device secret encryption key is not configured.");

        byte[] key;
        try
        {
            key = Base64UrlEncoder.DecodeBytes(encoded);
        }
        catch (Exception exception) when (exception is FormatException or ArgumentException)
        {
            throw new InvalidOperationException("Device secret encryption key is invalid.");
        }

        if (key.Length != KeyLength)
        {
            CryptographicOperations.ZeroMemory(key);
            throw new InvalidOperationException(
                "Device secret encryption key must decode to exactly 32 bytes.");
        }

        foreach (var otherSecret in new[]
        {
            configuration["DENTAL_JWT_SECRET"],
        })
        {
            if (string.IsNullOrEmpty(otherSecret)) continue;
            var otherBytes = Encoding.UTF8.GetBytes(otherSecret);
            var reused = otherBytes.Length == key.Length &&
                CryptographicOperations.FixedTimeEquals(key, otherBytes);
            CryptographicOperations.ZeroMemory(otherBytes);
            if (reused)
            {
                CryptographicOperations.ZeroMemory(key);
                throw new InvalidOperationException(
                    "Device secret encryption key must differ from all JWT signing secrets.");
            }
        }
        var rlsEncoded = configuration["DENTAL_RLS_HMAC_KEY"];
        if (rlsEncoded is { Length: 64 })
        {
            byte[]? rlsKey = null;
            try
            {
                rlsKey = Convert.FromHexString(rlsEncoded);
                if (CryptographicOperations.FixedTimeEquals(key, rlsKey))
                {
                    CryptographicOperations.ZeroMemory(key);
                    throw new InvalidOperationException("Device encryption and RLS signing require independent keys.");
                }
            }
            catch (FormatException) { /* RLS configuration validation reports malformed RLS keys. */ }
            finally { if (rlsKey is not null) CryptographicOperations.ZeroMemory(rlsKey); }
        }
        return key;
    }

    private static byte[] AssociatedData(Guid clinicId, Guid deviceId, string version) =>
        Encoding.UTF8.GetBytes(
            $"dental-device-secret:{version}:{clinicId:D}:{deviceId:D}");

    /// <summary>Rewraps a known device during its authenticated registration refresh.</summary>
    public static void Rewrap(TrustedDevice device, IConfiguration configuration)
    {
        if (device.SecretKeyVersion == ActiveVersion(configuration)) return;
        var plaintext = Unprotect(device, configuration);
        try
        {
            var envelope = Protect(plaintext, device.ClinicId, device.DeviceId, configuration);
            device.SecretKeyVersion = envelope.KeyVersion;
            device.SecretNonce = envelope.Nonce;
            device.SecretCiphertext = envelope.Ciphertext;
            device.SecretTag = envelope.Tag;
        }
        finally { CryptographicOperations.ZeroMemory(plaintext); }
    }

    public static ProtectedDeviceSecret Protect(
        ReadOnlySpan<byte> secret,
        Guid clinicId,
        Guid deviceId,
        IConfiguration configuration)
    {
        if (secret.Length != KeyLength || clinicId == Guid.Empty || deviceId == Guid.Empty)
            throw new ArgumentException("Invalid device secret or identity.");

        var nonce = RandomNumberGenerator.GetBytes(NonceLength);
        var ciphertext = new byte[secret.Length];
        var tag = new byte[TagLength];
        var version = ActiveVersion(configuration);
        var key = EncryptionKey(configuration, version);
        try
        {
            using var aes = new AesGcm(key, TagLength);
            aes.Encrypt(
                nonce,
                secret,
                ciphertext,
                tag,
                AssociatedData(clinicId, deviceId, version));
        }
        finally
        {
            CryptographicOperations.ZeroMemory(key);
        }

        return new ProtectedDeviceSecret(nonce, ciphertext, tag, version);
    }

    public static byte[] Unprotect(
        TrustedDevice device,
        IConfiguration configuration)
    {
        if (string.IsNullOrWhiteSpace(device.SecretKeyVersion) ||
            device.SecretNonce.Length != NonceLength ||
            device.SecretTag.Length != TagLength ||
            device.SecretCiphertext.Length != KeyLength)
            throw new InvalidOperationException("Stored device secret envelope is invalid or unsupported.");

        var plaintext = new byte[KeyLength];
        var key = EncryptionKey(configuration, device.SecretKeyVersion);
        try
        {
            using var aes = new AesGcm(key, TagLength);
            aes.Decrypt(
                device.SecretNonce,
                device.SecretCiphertext,
                device.SecretTag,
                plaintext,
                AssociatedData(device.ClinicId, device.DeviceId, device.SecretKeyVersion));
            return plaintext;
        }
        catch (CryptographicException)
        {
            CryptographicOperations.ZeroMemory(plaintext);
            throw new InvalidOperationException("Stored device secret could not be authenticated.");
        }
        finally
        {
            CryptographicOperations.ZeroMemory(key);
        }
    }
}
