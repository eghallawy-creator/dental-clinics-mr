using System.IdentityModel.Tokens.Jwt;
using System.Security.Cryptography;
using System.Text.Json;
using Dental.Api;
using Microsoft.Extensions.Configuration;
using Microsoft.IdentityModel.Tokens;
using Xunit;

namespace Dental.Api.Tests;

public sealed class PowerSyncTokenServiceTests
{
    private static IConfiguration Configuration(string keyPath, string endpoint = "http://127.0.0.1:8088") =>
        new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string, string?>
        {
            ["DENTAL_SYNC_RSA_PRIVATE_KEY_PATH"] = keyPath,
            ["DENTAL_SYNC_KEY_ID"] = "sync-test-key-1",
            ["DENTAL_SYNC_ISSUER"] = "dental-mr-sync-test",
            ["DENTAL_SYNC_AUDIENCE"] = "dental-powersync-test",
            ["DENTAL_POWERSYNC_ENDPOINT"] = endpoint,
            ["ASPNETCORE_ENVIRONMENT"] = "Development"
        }).Build();

    [Fact]
    public void IssuesFiveMinuteRs256TokenBoundToStaffClinicAndDevice()
    {
        using var generated = RSA.Create(2048);
        var pem = generated.ExportPkcs8PrivateKeyPem();
        var path = Path.Combine(Path.GetTempPath(), Guid.NewGuid() + ".pem");
        File.WriteAllText(path, pem);
        try
        {
            var service = new PowerSyncTokenService(Configuration(path));
            var staff = Guid.NewGuid();
            var clinic = Guid.NewGuid();
            var device = Guid.NewGuid();
            var issuedAt = DateTimeOffset.UtcNow;
            var token = service.Issue(staff, clinic, device, Roles.Dentist, issuedAt);

            using var verifier = RSA.Create();
            verifier.ImportFromPem(generated.ExportRSAPublicKeyPem());
            var handler = new JwtSecurityTokenHandler { MapInboundClaims = false };
            var principal = handler.ValidateToken(token, new TokenValidationParameters
            {
                ValidateIssuer = true,
                ValidIssuer = "dental-mr-sync-test",
                ValidateAudience = true,
                ValidAudience = "dental-powersync-test",
                ValidateIssuerSigningKey = true,
                IssuerSigningKey = new RsaSecurityKey(verifier),
                ValidateLifetime = true,
                ClockSkew = TimeSpan.FromSeconds(30)
            }, out var validated);

            Assert.Equal(staff.ToString("D"), principal.FindFirst("sub")?.Value);
            Assert.Equal(clinic.ToString("D"), principal.FindFirst("clinic_id")?.Value);
            Assert.Equal(device.ToString("D"), principal.FindFirst("device_id")?.Value);
            Assert.Equal(Roles.Dentist, principal.FindFirst("role")?.Value);
            Assert.Equal("sync", principal.FindFirst("scope")?.Value);
            Assert.Equal(PowerSyncTokenService.TokenLifetimeSeconds,
                (int)(validated.ValidTo - validated.ValidFrom).TotalSeconds);
            var decoded = handler.ReadJwtToken(token);
            Assert.Equal(PowerSyncTokenService.TokenLifetimeSeconds,
                Convert.ToInt64(decoded.Payload["exp"]) - Convert.ToInt64(decoded.Payload["iat"]));
            Assert.Equal("http://127.0.0.1:8088", service.Endpoint);
        }
        finally
        {
            File.Delete(path);
        }
    }

    [Fact]
    public void RefusesToIssueSyncTokensForPlatformOrUnknownRoles()
    {
        using var generated = RSA.Create(2048);
        var path = Path.Combine(Path.GetTempPath(), Guid.NewGuid() + ".pem");
        File.WriteAllText(path, generated.ExportPkcs8PrivateKeyPem());
        try
        {
            var service = new PowerSyncTokenService(Configuration(path));
            Assert.Throws<ArgumentException>(() => service.Issue(
                Guid.NewGuid(), Guid.NewGuid(), Guid.NewGuid(), Roles.PlatformAdmin));
            Assert.Throws<ArgumentException>(() => service.Issue(
                Guid.NewGuid(), Guid.NewGuid(), Guid.NewGuid(), "unknown"));
        }
        finally
        {
            File.Delete(path);
        }
    }

    [Fact]
    public void PublishesOnlyPublicRsaParametersInJwks()
    {
        using var generated = RSA.Create(2048);
        var path = Path.Combine(Path.GetTempPath(), Guid.NewGuid() + ".pem");
        File.WriteAllText(path, generated.ExportPkcs8PrivateKeyPem());
        try
        {
            var service = new PowerSyncTokenService(Configuration(path));
            using var document = JsonDocument.Parse(JsonSerializer.Serialize(service.PublicJwks()));
            var key = document.RootElement.GetProperty("keys")[0];
            var publicParameters = generated.ExportParameters(false);
            Assert.Equal("RSA", key.GetProperty("kty").GetString());
            Assert.Equal("RS256", key.GetProperty("alg").GetString());
            Assert.Equal("sync-test-key-1", key.GetProperty("kid").GetString());
            Assert.False(key.TryGetProperty("d", out _));
            Assert.Equal(Base64UrlEncoder.Encode(publicParameters.Modulus!),
                key.GetProperty("n").GetString());
            Assert.Equal(Base64UrlEncoder.Encode(publicParameters.Exponent!),
                key.GetProperty("e").GetString());
        }
        finally
        {
            File.Delete(path);
        }
    }

    [Fact]
    public void RejectsHttpEndpointOutsideDevelopment()
    {
        using var generated = RSA.Create(2048);
        var path = Path.Combine(Path.GetTempPath(), Guid.NewGuid() + ".pem");
        File.WriteAllText(path, generated.ExportPkcs8PrivateKeyPem());
        try
        {
            var configuration = new ConfigurationBuilder().AddInMemoryCollection(
                new Dictionary<string, string?>
                {
                    ["DENTAL_SYNC_RSA_PRIVATE_KEY_PATH"] = path,
                    ["DENTAL_SYNC_KEY_ID"] = "key-1",
                    ["DENTAL_POWERSYNC_ENDPOINT"] = "http://powersync.example.invalid",
                    ["ASPNETCORE_ENVIRONMENT"] = "Production"
                }).Build();
            Assert.Throws<InvalidOperationException>(() => new PowerSyncTokenService(configuration));
        }
        finally
        {
            File.Delete(path);
        }
    }

    [Fact]
    public void RejectsRsaKeysSmallerThan2048Bits()
    {
        using var generated = RSA.Create(1024);
        var path = Path.Combine(Path.GetTempPath(), Guid.NewGuid() + ".pem");
        File.WriteAllText(path, generated.ExportPkcs8PrivateKeyPem());
        try
        {
            Assert.Throws<InvalidOperationException>(() =>
                new PowerSyncTokenService(Configuration(path)));
        }
        finally
        {
            File.Delete(path);
        }
    }
}

public sealed class SyncDeviceRulesTests
{
    [Theory]
    [InlineData(Roles.Owner, true)]
    [InlineData(Roles.Dentist, true)]
    [InlineData(Roles.Assistant, true)]
    [InlineData(Roles.Reception, true)]
    [InlineData(Roles.Accountant, true)]
    [InlineData(Roles.PlatformAdmin, false)]
    [InlineData("unknown", false)]
    [InlineData(null, false)]
    public void SyncRoleAllowlistIsExplicit(string? role, bool expected) =>
        Assert.Equal(expected, SyncDeviceRules.CanSyncRole(role));

    [Fact]
    public void DeviceCredentialsRequireExactClinicStaffAndNonRevokedDevice()
    {
        var clinic = Guid.NewGuid();
        var staff = Guid.NewGuid();
        var device = new SyncDevice
        {
            Id = Guid.NewGuid(),
            ClinicId = clinic,
            StaffId = staff,
            DeviceName = "FAKE device"
        };

        Assert.True(SyncDeviceRules.CanIssueToken(device, clinic, staff));
        Assert.False(SyncDeviceRules.CanIssueToken(device, Guid.NewGuid(), staff));
        Assert.False(SyncDeviceRules.CanIssueToken(device, clinic, Guid.NewGuid()));
        device.RevokedAt = DateTimeOffset.UtcNow;
        Assert.False(SyncDeviceRules.CanIssueToken(device, clinic, staff));
    }

    [Fact]
    public void StaffCanRevokeOwnDeviceAndClinicOwnerCanRevokeAnotherDevice()
    {
        var clinic = Guid.NewGuid();
        var staff = Guid.NewGuid();
        var otherStaff = Guid.NewGuid();
        var device = new SyncDevice
        {
            Id = Guid.NewGuid(),
            ClinicId = clinic,
            StaffId = staff,
            DeviceName = "FAKE device"
        };

        Assert.True(SyncDeviceRules.CanRevoke(device, clinic, staff, false));
        Assert.True(SyncDeviceRules.CanRevoke(device, clinic, otherStaff, true));
        Assert.False(SyncDeviceRules.CanRevoke(device, clinic, otherStaff, false));
        Assert.False(SyncDeviceRules.CanRevoke(device, Guid.NewGuid(), otherStaff, true));
        Assert.True(SyncDeviceRules.CanView(device, clinic, staff, false));
        Assert.True(SyncDeviceRules.CanView(device, clinic, otherStaff, true));
        Assert.False(SyncDeviceRules.CanView(device, clinic, otherStaff, false));
        Assert.False(SyncDeviceRules.CanView(device, Guid.NewGuid(), otherStaff, true));
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("   ")]
    public void RejectsMissingDeviceName(string? name) =>
        Assert.False(SyncDeviceRules.ValidDeviceName(name));

    [Fact]
    public void RejectsOverlongOrControlCharacterDeviceNames()
    {
        Assert.False(SyncDeviceRules.ValidDeviceName(new string('x', 81)));
        Assert.False(SyncDeviceRules.ValidDeviceName("phone\nforged"));
        Assert.True(SyncDeviceRules.ValidDeviceName("FAKE Android phone"));
    }
}
