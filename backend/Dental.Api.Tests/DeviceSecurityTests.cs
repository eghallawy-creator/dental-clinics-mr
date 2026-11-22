using System.IdentityModel.Tokens.Jwt;
using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Dental.Api;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Http;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.FileProviders;
using Microsoft.IdentityModel.Tokens;
using Xunit;

namespace Dental.Api.Tests;

public sealed class DeviceSecurityTests
{
    private static IConfiguration Config(Dictionary<string, string?> values) =>
        new ConfigurationBuilder().AddInMemoryCollection(values).Build();

    [Fact]
    public void EncryptionRootKeyCannotBeReusedForRlsSigning()
    {
        var key = RandomNumberGenerator.GetBytes(32);
        Assert.Throws<InvalidOperationException>(() => DeviceSecretProtector.ValidateKey(Config(new()
        {
            ["DENTAL_DEVICE_SECRET_ENCRYPTION_KEY"] = Base64UrlEncoder.Encode(key),
            ["DENTAL_RLS_HMAC_KEY"] = Convert.ToHexString(key)
        })));
    }

    [Fact]
    public void DeviceEnvelopesAuthenticateClinicDeviceAndCiphertext()
    {
        var key = Base64UrlEncoder.Encode(RandomNumberGenerator.GetBytes(32));
        var config = Config(new() { ["DENTAL_DEVICE_SECRET_ENCRYPTION_KEY"] = key });
        var secret = RandomNumberGenerator.GetBytes(32);
        var device = new TrustedDevice { ClinicId = Guid.NewGuid(), DeviceId = Guid.NewGuid() };
        var box = DeviceSecretProtector.Protect(secret, device.ClinicId, device.DeviceId, config);
        device.SecretKeyVersion = box.KeyVersion;
        device.SecretNonce = box.Nonce;
        device.SecretCiphertext = box.Ciphertext;
        device.SecretTag = box.Tag;
        Assert.Equal(secret, DeviceSecretProtector.Unprotect(device, config));
        var clinicId = device.ClinicId;
        device.ClinicId = Guid.NewGuid();
        Assert.Throws<InvalidOperationException>(() => DeviceSecretProtector.Unprotect(device, config));
        device.ClinicId = clinicId;
        var deviceId = device.DeviceId;
        device.DeviceId = Guid.NewGuid();
        Assert.Throws<InvalidOperationException>(() => DeviceSecretProtector.Unprotect(device, config));
        device.DeviceId = deviceId;
        device.SecretCiphertext[0] ^= 1;
        Assert.Throws<InvalidOperationException>(() => DeviceSecretProtector.Unprotect(device, config));
    }

    [Fact]
    public void DeviceEncryptionRotationRetainsOldEnvelopeUntilOldKeyIsRetired()
    {
        var oldKey = Base64UrlEncoder.Encode(RandomNumberGenerator.GetBytes(32));
        var newKey = Base64UrlEncoder.Encode(RandomNumberGenerator.GetBytes(32));
        var legacy = Config(new() { ["DENTAL_DEVICE_SECRET_ENCRYPTION_KEY"] = oldKey });
        var secret = RandomNumberGenerator.GetBytes(32);
        var device = new TrustedDevice { ClinicId = Guid.NewGuid(), DeviceId = Guid.NewGuid() };
        var box = DeviceSecretProtector.Protect(secret, device.ClinicId, device.DeviceId, legacy);
        device.SecretKeyVersion = box.KeyVersion;
        device.SecretNonce = box.Nonce;
        device.SecretCiphertext = box.Ciphertext;
        device.SecretTag = box.Tag;
        var rotated = Config(new()
        {
            ["DENTAL_DEVICE_SECRET_ENCRYPTION_ACTIVE_VERSION"] = "v2",
            ["DENTAL_DEVICE_SECRET_ENCRYPTION_KEYS:v1"] = oldKey,
            ["DENTAL_DEVICE_SECRET_ENCRYPTION_KEYS:v2"] = newKey
        });
        Assert.Equal(secret, DeviceSecretProtector.Unprotect(device, rotated));
        Assert.Equal("v2", DeviceSecretProtector.Protect(secret, device.ClinicId, device.DeviceId, rotated).KeyVersion);
        var retired = Config(new()
        {
            ["DENTAL_DEVICE_SECRET_ENCRYPTION_ACTIVE_VERSION"] = "v2",
            ["DENTAL_DEVICE_SECRET_ENCRYPTION_KEYS:v2"] = newKey
        });
        Assert.Throws<InvalidOperationException>(() => DeviceSecretProtector.Unprotect(device, retired));
        DeviceSecretProtector.Rewrap(device, rotated);
        Assert.Equal("v2", device.SecretKeyVersion);
        Assert.Equal(secret, DeviceSecretProtector.Unprotect(device, retired));
    }

    [Fact]
    public void OfflineLeaseNeedsServerSignatureEvenIfDeviceProofSecretIsKnown()
    {
        var directory = Path.Combine(Path.GetTempPath(), "dental-lease-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(directory);
        try
        {
            using var rsa = RSA.Create(2048);
            var path = Path.Combine(directory, "private.pem");
            File.WriteAllText(path, rsa.ExportRSAPrivateKeyPem());
            if (!OperatingSystem.IsWindows()) File.SetUnixFileMode(path, UnixFileMode.UserRead | UnixFileMode.UserWrite);
            var service = new OfflineLeaseSigningService(Config(new()
            {
                ["DENTAL_OFFLINE_LEASE_RSA_PRIVATE_KEY_PATH"] = path,
                ["DENTAL_OFFLINE_LEASE_KEY_ID"] = "offline-test-v1"
            }));
            var now = DateTimeOffset.UtcNow;
            var clinicId = Guid.NewGuid();
            var deviceId = Guid.NewGuid();
            var handler = new JwtSecurityTokenHandler { MapInboundClaims = false };
            var token = service.Issue(Guid.NewGuid(), clinicId, deviceId, Roles.Dentist, now);
            var parsed = handler.ReadJwtToken(token);
            Assert.Equal("RS256", parsed.Header.Alg);
            Assert.Equal("offline-test-v1", parsed.Header.Kid);
            Assert.Equal(deviceId.ToString("D"), parsed.Payload["device_id"]);
            Assert.Equal("patients", parsed.Payload["offline_write"]);
            Assert.Equal(DeviceEndpoints.OfflineLeaseLifetimeSeconds, parsed.Payload.Expiration - parsed.Payload.IssuedAt);
            using var publicRsa = RSA.Create();
            publicRsa.ImportParameters(rsa.ExportParameters(false));
            var validation = new TokenValidationParameters
            {
                ValidIssuer = OfflineLeaseSigningService.Issuer, ValidAudience = OfflineLeaseSigningService.Audience,
                ValidateIssuerSigningKey = true, IssuerSigningKey = new RsaSecurityKey(publicRsa),
                ValidAlgorithms = [SecurityAlgorithms.RsaSha256], ClockSkew = TimeSpan.Zero
            };
            Assert.NotNull(handler.ValidateToken(token, validation, out _));
            var attackerHeader = new JwtHeader(new SigningCredentials(
                new SymmetricSecurityKey(RandomNumberGenerator.GetBytes(32)) { KeyId = service.KeyId },
                SecurityAlgorithms.HmacSha256));
            var forged = handler.WriteToken(new JwtSecurityToken(attackerHeader, parsed.Payload));
            Assert.ThrowsAny<SecurityTokenException>(() => handler.ValidateToken(forged, validation, out _));
            var parts = token.Split('.');
            var altered = JsonSerializer.Deserialize<Dictionary<string, object>>(Base64UrlEncoder.Decode(parts[1]))!;
            altered["clinic_id"] = Guid.NewGuid().ToString("D");
            var tampered = parts[0] + "." + Base64UrlEncoder.Encode(JsonSerializer.Serialize(altered)) + "." + parts[2];
            Assert.ThrowsAny<SecurityTokenException>(() => handler.ValidateToken(tampered, validation, out _));
            Assert.Throws<UnauthorizedAccessException>(() => service.Issue(Guid.NewGuid(), clinicId, deviceId, Roles.PlatformAdmin, now));
            var publicJson = JsonSerializer.Serialize(service.PublicJwk());
            Assert.DoesNotContain("\"d\":", publicJson);
            Assert.DoesNotContain("PRIVATE", publicJson);
        }
        finally { Directory.Delete(directory, true); }
    }

    [Theory]
    [InlineData("Development", "127.0.0.1", "localhost", "http", true)]
    [InlineData("Development", "198.51.100.9", "localhost", "http", false)]
    [InlineData("Production", "127.0.0.1", "localhost", "http", false)]
    [InlineData("Production", "198.51.100.9", "api.example.invalid", "https", true)]
    public void HttpsExceptionRequiresAnActualLocalDevelopmentConnection(
        string environment, string remoteIp, string host, string scheme, bool allowed)
    {
        var context = new DefaultHttpContext();
        context.RequestServices = new ServiceCollection()
            .AddSingleton<IWebHostEnvironment>(new TestEnvironment { EnvironmentName = environment }).BuildServiceProvider();
        context.Connection.RemoteIpAddress = IPAddress.Parse(remoteIp);
        context.Request.Host = new HostString(host);
        context.Request.Scheme = scheme;
        Assert.Equal(allowed, DeviceEndpoints.IsSecureTransport(context));
    }

    private sealed class TestEnvironment : IWebHostEnvironment
    {
        public string EnvironmentName { get; set; } = "";
        public string ApplicationName { get; set; } = "test";
        public string ContentRootPath { get; set; } = "";
        public string WebRootPath { get; set; } = "";
        public IFileProvider ContentRootFileProvider { get; set; } = new NullFileProvider();
        public IFileProvider WebRootFileProvider { get; set; } = new NullFileProvider();
    }
}
