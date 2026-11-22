using System.Security.Cryptography;
using System.Text;
using Dental.Api;
using Microsoft.Extensions.Configuration;
using Microsoft.IdentityModel.Tokens;
using Xunit;

namespace Dental.Api.Tests;

public sealed class DeviceSecretProtectorTests
{
    private static IConfiguration Configuration(string key =
        "MDEyMzQ1Njc4OWFiY2RlZjAxMjM0NTY3ODlhYmNkZWY") =>
        new ConfigurationBuilder()
            .AddInMemoryCollection(new Dictionary<string, string?>
            {
                ["DENTAL_DEVICE_SECRET_ENCRYPTION_KEY"] = key
            })
            .Build();

    [Fact]
    public void ProtectsAndRestoresADeviceSecretWithClinicAndDeviceBoundAad()
    {
        var clinicId = Guid.NewGuid();
        var deviceId = Guid.NewGuid();
        var secret = RandomNumberGenerator.GetBytes(32);

        var protectedSecret = DeviceSecretProtector.Protect(
            secret, clinicId, deviceId, Configuration());
        var device = new TrustedDevice
        {
            ClinicId = clinicId,
            DeviceId = deviceId,
            SecretKeyVersion = protectedSecret.KeyVersion,
            SecretNonce = protectedSecret.Nonce,
            SecretCiphertext = protectedSecret.Ciphertext,
            SecretTag = protectedSecret.Tag
        };

        Assert.NotEqual(Convert.ToBase64String(secret),
            Convert.ToBase64String(protectedSecret.Ciphertext));
        Assert.Equal(secret, DeviceSecretProtector.Unprotect(device, Configuration()));

        device.DeviceId = Guid.NewGuid();
        Assert.Throws<InvalidOperationException>(
            () => DeviceSecretProtector.Unprotect(device, Configuration()));
    }

    [Fact]
    public void TamperedCiphertextAndWrongMasterKeyFailClosed()
    {
        var clinicId = Guid.NewGuid();
        var deviceId = Guid.NewGuid();
        var secret = RandomNumberGenerator.GetBytes(32);
        var envelope = DeviceSecretProtector.Protect(
            secret, clinicId, deviceId, Configuration());
        envelope.Ciphertext[0] ^= 0x01;

        var tampered = new TrustedDevice
        {
            ClinicId = clinicId,
            DeviceId = deviceId,
            SecretKeyVersion = envelope.KeyVersion,
            SecretNonce = envelope.Nonce,
            SecretCiphertext = envelope.Ciphertext,
            SecretTag = envelope.Tag
        };
        Assert.Throws<InvalidOperationException>(
            () => DeviceSecretProtector.Unprotect(tampered, Configuration()));

        var otherKey = Base64UrlEncoder.Encode(
            Encoding.UTF8.GetBytes("Different_32_byte_device_master_key"));
        Assert.Throws<InvalidOperationException>(
            () => DeviceSecretProtector.Unprotect(
                new TrustedDevice
                {
                    ClinicId = clinicId,
                    DeviceId = deviceId,
                    SecretKeyVersion = envelope.KeyVersion,
                    SecretNonce = envelope.Nonce,
                    SecretCiphertext = envelope.Ciphertext,
                    SecretTag = envelope.Tag
                },
                Configuration(otherKey)));
    }

    [Theory]
    [InlineData("")]
    [InlineData("not-base64")]
    [InlineData("MDEyMzQ1")]
    public void MissingMalformedOrShortMasterKeyFailsClosed(string key)
    {
        Assert.Throws<InvalidOperationException>(() =>
            DeviceSecretProtector.Protect(
                new byte[32], Guid.NewGuid(), Guid.NewGuid(), Configuration(key)));
    }
}
