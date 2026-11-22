using System.IdentityModel.Tokens.Jwt;
using System.Security.Claims;
using System.Text;
using System.Text.Json;
using Dental.Api;
using Microsoft.Extensions.Configuration;
using Microsoft.IdentityModel.Tokens;
using Xunit;

namespace Dental.Api.Tests;

public sealed class PowerSyncTokenServiceTests
{
    private static (PowerSyncTokenService Service, string Directory, RSA PublicKey) CreateService(
        string? endpoint = "https://sync.example.invalid",
        int keySize = 2048)
    {
        var folder = Path.Combine(Path.GetTempPath(), "dental-powersync-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(folder);
        var privatePath = Path.Combine(folder, "private.pem");
        using var generated = RSA.Create(keySize);
        File.WriteAllText(privatePath, generated.ExportRSAPrivateKeyPem());
        if (!OperatingSystem.IsWindows())
            File.SetUnixFileMode(privatePath, UnixFileMode.UserRead | UnixFileMode.UserWrite);

        var publicKey = RSA.Create();
        publicKey.ImportFromPem(generated.ExportSubjectPublicKeyInfoPem());
        var configuration = new ConfigurationBuilder()
            .AddInMemoryCollection(new Dictionary<string, string?>
            {
                ["DENTAL_SYNC_RSA_PRIVATE_KEY_PATH"] = privatePath,
                ["DENTAL_SYNC_KEY_ID"] = "dental-powersync-test-v1",
                ["DENTAL_SYNC_ISSUER"] = "dental-mr-sync-test",
                ["DENTAL_SYNC_AUDIENCE"] = "dental-powersync",
                ["DENTAL_POWERSYNC_ENDPOINT"] = endpoint,
                ["ASPNETCORE_ENVIRONMENT"] = "Production"
            })
            .Build();
        return (new PowerSyncTokenService(configuration), folder, publicKey);
    }

    private static ClaimsPrincipal ClinicUser(Guid actorId, Guid clinicId, string role)
    {
        var identity = new ClaimsIdentity(
        [
            new Claim("sub", actorId.ToString("D")),
            new Claim("clinic_id", clinicId.ToString("D")),
            new Claim(ClaimTypes.Role, role)
        ], "test");
        return new ClaimsPrincipal(identity);
    }

    [Fact]
    public void IssuesFiveMinuteRs256TokenWithSignedPowerSyncParameters()
    {
        var (service, folder, publicKey) = CreateService();
        try
        {
            var actorId = Guid.NewGuid();
            var clinicId = Guid.NewGuid();
            var deviceId = Guid.NewGuid();
            var now = DateTimeOffset.UtcNow;
            var token = service.Issue(actorId, clinicId, deviceId, Roles.Dentist, now);

            var handler = new JwtSecurityTokenHandler();
            var parsed = handler.ReadJwtToken(token);
            Assert.Equal("RS256", parsed.Header.Alg);
            Assert.Equal("dental-powersync-test-v1", parsed.Header.Kid);
            Assert.Equal("dental-mr-sync-test", parsed.Issuer);
            Assert.Equal("dental-powersync", parsed.Audiences.Single());
            Assert.Equal(actorId.ToString("D"), parsed.Subject);
            Assert.InRange(
                (parsed.ValidTo - parsed.IssuedAt).TotalSeconds,
                PowerSyncTokenService.TokenLifetimeSeconds - 1,
                PowerSyncTokenService.TokenLifetimeSeconds + 1);

            var segments = token.Split('.');
            using var payload = JsonDocument.Parse(
                Encoding.UTF8.GetString(Base64UrlEncoder.DecodeBytes(segments[1])));
            var root = payload.RootElement;
            Assert.Equal(clinicId.ToString("D"), root.GetProperty("clinic_id").GetString());
            Assert.Equal(deviceId.ToString("D"), root.GetProperty("device_id").GetString());
            Assert.Equal("clinic_sync:read", root.GetProperty("scope").GetString());
            var parameters = root.GetProperty("parameters");
            Assert.Equal(clinicId.ToString("D"), parameters.GetProperty("clinic_id").GetString());
            Assert.Equal(deviceId.ToString("D"), parameters.GetProperty("device_id").GetString());
            Assert.Equal("clinic_sync:read", parameters.GetProperty("scope").GetString());
            Assert.Equal(Roles.Dentist, parameters.GetProperty("role").GetString());

            var principal = handler.ValidateToken(token, new TokenValidationParameters
            {
                ValidateIssuer = true,
                ValidIssuer = service.Issuer,
                ValidateAudience = true,
                ValidAudience = service.Audience,
                ValidateIssuerSigningKey = true,
                IssuerSigningKey = new RsaSecurityKey(publicKey),
                ValidateLifetime = true,
                ClockSkew = TimeSpan.FromSeconds(2)
            }, out _);
            Assert.True(principal.Identity?.IsAuthenticated);
        }
        finally
        {
            publicKey.Dispose();
            Directory.Delete(folder, recursive: true);
        }
    }

    [Fact]
    public void JwksContainsPublicParametersOnly()
    {
        var (service, folder, publicKey) = CreateService();
        try
        {
            var json = JsonSerializer.Serialize(service.PublicJwks());
            using var document = JsonDocument.Parse(json);
            var key = document.RootElement.GetProperty("keys")[0];
            Assert.Equal("RSA", key.GetProperty("kty").GetString());
            Assert.Equal("RS256", key.GetProperty("alg").GetString());
            Assert.Equal("dental-powersync-test-v1", key.GetProperty("kid").GetString());
            Assert.True(key.TryGetProperty("n", out _));
            Assert.True(key.TryGetProperty("e", out _));
            Assert.False(key.TryGetProperty("d", out _));
            Assert.False(key.TryGetProperty("p", out _));
            Assert.False(key.TryGetProperty("q", out _));
        }
        finally
        {
            publicKey.Dispose();
            Directory.Delete(folder, recursive: true);
        }
    }

    [Fact]
    public void PlatformAdminAndEmptyDeviceCannotReceiveClinicSyncToken()
    {
        var (service, folder, publicKey) = CreateService();
        try
        {
            Assert.Throws<UnauthorizedAccessException>(() =>
                service.Issue(Guid.NewGuid(), Guid.NewGuid(), Guid.NewGuid(), Roles.PlatformAdmin));
            Assert.Throws<UnauthorizedAccessException>(() =>
                service.Issue(Guid.NewGuid(), Guid.NewGuid(), Guid.Empty, Roles.Owner));
        }
        finally
        {
            publicKey.Dispose();
            Directory.Delete(folder, recursive: true);
        }
    }

    [Fact]
    public void RejectsSmallRsaKeyAndNonHttpsServiceEndpoint()
    {
        var smallFolder = Path.Combine(Path.GetTempPath(), "dental-powersync-small-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(smallFolder);
        try
        {
            var path = Path.Combine(smallFolder, "private.pem");
            using var rsa = RSA.Create(1024);
            File.WriteAllText(path, rsa.ExportRSAPrivateKeyPem());
            if (!OperatingSystem.IsWindows())
                File.SetUnixFileMode(path, UnixFileMode.UserRead | UnixFileMode.UserWrite);
            var config = new ConfigurationBuilder()
                .AddInMemoryCollection(new Dictionary<string, string?>
                {
                    ["DENTAL_SYNC_RSA_PRIVATE_KEY_PATH"] = path,
                    ["DENTAL_SYNC_KEY_ID"] = "small-key",
                    ["DENTAL_POWERSYNC_ENDPOINT"] = "https://sync.example.invalid"
                })
                .Build();
            Assert.Throws<InvalidOperationException>(() => new PowerSyncTokenService(config));
        }
        finally
        {
            Directory.Delete(smallFolder, recursive: true);
        }

        var invalidFolder = Path.Combine(Path.GetTempPath(), "dental-powersync-http-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(invalidFolder);
        try
        {
            var path = Path.Combine(invalidFolder, "private.pem");
            using var rsa = RSA.Create(2048);
            File.WriteAllText(path, rsa.ExportRSAPrivateKeyPem());
            if (!OperatingSystem.IsWindows())
                File.SetUnixFileMode(path, UnixFileMode.UserRead | UnixFileMode.UserWrite);
            var config = new ConfigurationBuilder()
                .AddInMemoryCollection(new Dictionary<string, string?>
                {
                    ["DENTAL_SYNC_RSA_PRIVATE_KEY_PATH"] = path,
                    ["DENTAL_SYNC_KEY_ID"] = "http-key",
                    ["DENTAL_POWERSYNC_ENDPOINT"] = "http://sync.example.invalid"
                })
                .Build();
            Assert.Throws<InvalidOperationException>(() => new PowerSyncTokenService(config));
        }
        finally
        {
            Directory.Delete(invalidFolder, recursive: true);
        }
    }

    [Fact]
    public void RequiresOwnerOnlyPrivateKeyPermissionsOnUnix()
    {
        if (OperatingSystem.IsWindows()) return;
        var (service, folder, publicKey) = CreateService();
        try
        {
            var path = Path.Combine(folder, "private.pem");
            File.SetUnixFileMode(path, UnixFileMode.UserRead | UnixFileMode.UserWrite |
                UnixFileMode.GroupRead);
            var configuration = new ConfigurationBuilder()
                .AddInMemoryCollection(new Dictionary<string, string?>
                {
                    ["DENTAL_SYNC_RSA_PRIVATE_KEY_PATH"] = path,
                    ["DENTAL_SYNC_KEY_ID"] = "dental-powersync-test-v1",
                    ["DENTAL_POWERSYNC_ENDPOINT"] = "https://sync.example.invalid"
                })
                .Build();
            Assert.Throws<InvalidOperationException>(() => new PowerSyncTokenService(configuration));
        }
        finally
        {
            publicKey.Dispose();
            Directory.Delete(folder, recursive: true);
        }
    }
}
