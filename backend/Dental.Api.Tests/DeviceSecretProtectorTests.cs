using System.Security.Cryptography;
using System.Text;
using Dental.Api;
using Microsoft.Extensions.Configuration;
using Microsoft.IdentityModel.Tokens;
using Xunit;

namespace Dental.Api.Tests;

public sealed class DeviceSecretProtectorTests
{
    private static IConfiguration Config(byte[]? key = null, string? jwtSecret = null)
    {
        key ??= RandomNumberGenerator.GetBytes(32);
        return new ConfigurationBuilder()
            .AddInMemoryCollection(new Dictionary<string, string?>
            {
                ["DENTAL_DEVICE_SECRET_ENCRYPTION_KEY"] = Base64UrlEncoder.Encode(key),
                ["DENTAL_JWT_SECRET"] = jwtSecret
            })
            .Build();
    }

    private static TrustedDevice ToEntity(
        ProtectedDeviceSecret envelope,
        Guid clinicId,
        Guid deviceId) => new()
    {
        ClinicId = clinicId,
        DeviceId = deviceId,
        SecretKeyVersion = envelope.KeyVersion,
        SecretNonce = envelope.Nonce,
        SecretCiphertext = envelope.Ciphertext,
        SecretTag = envelope.Tag
    };

    [Fact]
    public void ProtectAndUnprotectRoundTripUsesAuthenticatedEnvelope()
    {
        var key = RandomNumberGenerator.GetBytes(32);
        var secret = RandomNumberGenerator.GetBytes(32);
        var clinicId = Guid.NewGuid();
        var deviceId = Guid.NewGuid();
        var configuration = Config(key);

        var envelope = DeviceSecretProtector.Protect(secret, clinicId, deviceId, configuration);
        var entity = ToEntity(envelope, clinicId, deviceId);
        var plaintext = DeviceSecretProtector.Unprotect(entity, configuration);

        Assert.Equal(secret, plaintext);
        Assert.Equal("v1", envelope.KeyVersion);
        Assert.Equal(12, envelope.Nonce.Length);
        Assert.Equal(32, envelope.Ciphertext.Length);
        Assert.Equal(16, envelope.Tag.Length);
        CryptographicOperations.ZeroMemory(plaintext);
        CryptographicOperations.ZeroMemory(key);
        CryptographicOperations.ZeroMemory(secret);
    }

    [Fact]
    public void AssociatedDataPreventsMovingSecretBetweenClinicsOrDevices()
    {
        var configuration = Config();
        var secret = RandomNumberGenerator.GetBytes(32);
        var clinicId = Guid.NewGuid();
        var deviceId = Guid.NewGuid();
        var envelope = DeviceSecretProtector.Protect(secret, clinicId, deviceId, configuration);

        Assert.Throws<InvalidOperationException>(() =>
            DeviceSecretProtector.Unprotect(ToEntity(envelope, Guid.NewGuid(), deviceId), configuration));
        Assert.Throws<InvalidOperationException>(() =>
            DeviceSecretProtector.Unprotect(ToEntity(envelope, clinicId, Guid.NewGuid()), configuration));
        CryptographicOperations.ZeroMemory(secret);
    }

    [Fact]
    public void TamperedCiphertextOrTagIsRejected()
    {
        var configuration = Config();
        var secret = RandomNumberGenerator.GetBytes(32);
        var clinicId = Guid.NewGuid();
        var deviceId = Guid.NewGuid();
        var envelope = DeviceSecretProtector.Protect(secret, clinicId, deviceId, configuration);

        var tamperedCiphertext = envelope.Ciphertext.ToArray();
        tamperedCiphertext[0] ^= 0x01;
        var badCiphertext = ToEntity(envelope, clinicId, deviceId);
        badCiphertext.SecretCiphertext = tamperedCiphertext;
        Assert.Throws<InvalidOperationException>(() =>
            DeviceSecretProtector.Unprotect(badCiphertext, configuration));

        var tamperedTag = envelope.Tag.ToArray();
        tamperedTag[0] ^= 0x01;
        var badTag = ToEntity(envelope, clinicId, deviceId);
        badTag.SecretTag = tamperedTag;
        Assert.Throws<InvalidOperationException>(() =>
            DeviceSecretProtector.Unprotect(badTag, configuration));
        CryptographicOperations.ZeroMemory(secret);
    }

    [Fact]
    public void RequiresThirtyTwoByteEncryptionKeyAndRejectsKeyReuse()
    {
        var invalid = new ConfigurationBuilder()
            .AddInMemoryCollection(new Dictionary<string, string?>
            {
                ["DENTAL_DEVICE_SECRET_ENCRYPTION_KEY"] = Base64UrlEncoder.Encode(new byte[31])
            })
            .Build();
        Assert.Throws<InvalidOperationException>(() => DeviceSecretProtector.ValidateKey(invalid));

        var sameKey = Enumerable.Range(0, 32).Select(x => (byte)('a' + (x % 26))).ToArray();
        var reused = Config(sameKey, Encoding.UTF8.GetString(sameKey));
        Assert.Throws<InvalidOperationException>(() => DeviceSecretProtector.ValidateKey(reused));
        CryptographicOperations.ZeroMemory(sameKey);
    }
}
