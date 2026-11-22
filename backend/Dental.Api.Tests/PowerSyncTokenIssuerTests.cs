using System.IdentityModel.Tokens.Jwt;
using System.Security.Claims;
using System.Text;
using System.Text.Json;
using Dental.Api;
using Microsoft.Extensions.Configuration;
using Microsoft.IdentityModel.Tokens;
using Xunit;

namespace Dental.Api.Tests;

public sealed class PowerSyncTokenIssuerTests
{
    private const string Secret =
        "Synthetic_PowerSync_CI_Secret_Only_0123456789_ABCDEF";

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

    private static IConfiguration Configuration(string secret = Secret) =>
        new ConfigurationBuilder()
            .AddInMemoryCollection(new Dictionary<string, string?>
            {
                ["DENTAL_JWT_SECRET"] = "Different_API_Signing_Key_For_Unit_Tests_0123456789",
                ["DENTAL_POWERSYNC_JWT_SECRET"] = secret
            })
            .Build();

    [Fact]
    public void IssuesShortLivedSignedTokenWithClinicAndRoleParameters()
    {
        var actorId = Guid.NewGuid();
        var clinicId = Guid.NewGuid();
        var now = DateTimeOffset.UtcNow;
        var deviceId = Guid.NewGuid();
        var token = PowerSyncTokenIssuer.Issue(
            ClinicUser(actorId, clinicId, Roles.Dentist),
            Configuration(),
            now,
            deviceId);

        var handler = new JwtSecurityTokenHandler();
        var parsed = handler.ReadJwtToken(token);
        Assert.Equal(PowerSyncTokenIssuer.Audience, parsed.Audiences.Single());
        Assert.Equal("dental-mr", parsed.Issuer);
        Assert.Equal(actorId.ToString("D"), parsed.Subject);
        Assert.Equal(PowerSyncTokenIssuer.KeyId, parsed.Header.Kid);
        Assert.InRange(
            (parsed.ValidTo - parsed.IssuedAt).TotalSeconds,
            PowerSyncTokenIssuer.LifetimeSeconds - 1,
            PowerSyncTokenIssuer.LifetimeSeconds + 1);

        var segments = token.Split('.');
        Assert.Equal(3, segments.Length);
        using var payload = JsonDocument.Parse(
            Encoding.UTF8.GetString(Base64UrlEncoder.DecodeBytes(segments[1])));
        var root = payload.RootElement;
        Assert.Equal(clinicId.ToString("D"), root.GetProperty("clinic_id").GetString());
        Assert.Equal("clinic_sync:read", root.GetProperty("scope").GetString());
        Assert.Equal(deviceId.ToString("D"), root.GetProperty("device_id").GetString());
        var parameters = root.GetProperty("parameters");
        Assert.Equal(deviceId.ToString("D"), parameters.GetProperty("device_id").GetString());
        Assert.Equal(clinicId.ToString("D"), parameters.GetProperty("clinic_id").GetString());
        Assert.Equal(Roles.Dentist, parameters.GetProperty("role").GetString());
        Assert.True(root.GetProperty("iat").GetInt64() > 0);
        Assert.True(root.GetProperty("exp").GetInt64() > root.GetProperty("iat").GetInt64());

        var principal = handler.ValidateToken(token, new TokenValidationParameters
        {
            ValidateIssuer = true,
            ValidIssuer = "dental-mr",
            ValidateAudience = true,
            ValidAudience = PowerSyncTokenIssuer.Audience,
            ValidateIssuerSigningKey = true,
            IssuerSigningKey = new SymmetricSecurityKey(Encoding.UTF8.GetBytes(Secret)),
            ValidateLifetime = true,
            ClockSkew = TimeSpan.FromSeconds(2)
        }, out _);
        Assert.True(principal.Identity?.IsAuthenticated);
    }

    [Fact]
    public void DeviceBoundSyncTokenIncludesDeviceInSignedClaimsAndParameters()
    {
        var actorId = Guid.NewGuid();
        var clinicId = Guid.NewGuid();
        var deviceId = Guid.NewGuid();
        var token = PowerSyncTokenIssuer.Issue(
            ClinicUser(actorId, clinicId, Roles.Dentist),
            Configuration(),
            deviceId: deviceId);

        var segments = token.Split('.');
        using var payload = JsonDocument.Parse(
            Encoding.UTF8.GetString(Base64UrlEncoder.DecodeBytes(segments[1])));
        var root = payload.RootElement;
        Assert.Equal(deviceId.ToString("D"), root.GetProperty("device_id").GetString());
        Assert.Equal(deviceId.ToString("D"),
            root.GetProperty("parameters").GetProperty("device_id").GetString());
        Assert.Equal(clinicId.ToString("D"),
            root.GetProperty("parameters").GetProperty("clinic_id").GetString());
    }

    [Fact]
    public void PlatformAdminCannotReceiveClinicSyncToken()
    {
        var principal = ClinicUser(Guid.NewGuid(), Guid.NewGuid(), Roles.PlatformAdmin);
        Assert.Throws<UnauthorizedAccessException>(
            () => PowerSyncTokenIssuer.Issue(principal, Configuration(), deviceId: Guid.NewGuid()));
    }

    [Fact]
    public void ReusingApiSigningKeyFailsClosed()
    {
        var principal = ClinicUser(Guid.NewGuid(), Guid.NewGuid(), Roles.Owner);
        var config = new ConfigurationBuilder()
            .AddInMemoryCollection(new Dictionary<string, string?>
            {
                ["DENTAL_JWT_SECRET"] = Secret,
                ["DENTAL_POWERSYNC_JWT_SECRET"] = Secret
            })
            .Build();
        Assert.Throws<InvalidOperationException>(
            () => PowerSyncTokenIssuer.Issue(principal, config, deviceId: Guid.NewGuid()));
    }

    [Theory]
    [InlineData("")]
    [InlineData("too-short")]
    public void MissingOrShortSyncSigningKeyFailsClosed(string secret)
    {
        var principal = ClinicUser(Guid.NewGuid(), Guid.NewGuid(), Roles.Owner);
        Assert.Throws<InvalidOperationException>(
            () => PowerSyncTokenIssuer.Issue(principal, Configuration(secret), deviceId: Guid.NewGuid()));
    }
    [Fact]
    public void EmptyDeviceIdIsRejected()
    {
        var principal = ClinicUser(Guid.NewGuid(), Guid.NewGuid(), Roles.Owner);
        Assert.Throws<UnauthorizedAccessException>(() =>
            PowerSyncTokenIssuer.Issue(principal, Configuration(), deviceId: Guid.Empty));
    }

}
