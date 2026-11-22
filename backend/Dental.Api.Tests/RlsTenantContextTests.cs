using Dental.Api;
using Microsoft.Extensions.Configuration;
using Xunit;

namespace Dental.Api.Tests;

public sealed class RlsTenantContextTests
{
    private static IConfiguration Config(string? key = null) =>
        new ConfigurationBuilder()
            .AddInMemoryCollection(new Dictionary<string, string?>
            {
                ["DENTAL_RLS_HMAC_KEY"] = key ??
                    "c3e5f0a91b2d4c6e8f1023456789abcdeffedcba9876543210aabbccddeeff00"
            })
            .Build();

    [Fact]
    public void ClinicRoleCanOnlySignItsOwnNonReservedTenant()
    {
        var clinicId = Guid.NewGuid();

        var signature = RlsTenantContext.CreateSignature(
            clinicId, Roles.Owner, Config());

        Assert.Matches("^[0-9a-f]{64}$", signature);
    }

    [Fact]
    public void PlatformAdminMustUseReservedPlatformTenant()
    {
        var signature = RlsTenantContext.CreateSignature(
            Guid.Parse(Security.PlatformTenantId),
            Roles.PlatformAdmin,
            Config());

        Assert.Matches("^[0-9a-f]{64}$", signature);
    }

    [Fact]
    public void PlatformAdminCannotBeSignedForAClinicTenant()
    {
        Assert.Throws<UnauthorizedAccessException>(() =>
            RlsTenantContext.CreateSignature(
                Guid.NewGuid(), Roles.PlatformAdmin, Config()));
    }

    [Fact]
    public void ClinicRoleCannotBeSignedForPlatformTenant()
    {
        Assert.Throws<UnauthorizedAccessException>(() =>
            RlsTenantContext.CreateSignature(
                Guid.Parse(Security.PlatformTenantId), Roles.Owner, Config()));
    }

    [Fact]
    public void MissingRoleIsRejected()
    {
        Assert.Throws<ArgumentException>(() =>
            RlsTenantContext.CreateSignature(Guid.NewGuid(), " ", Config()));
    }

    [Fact]
    public void InvalidHmacKeyLengthIsRejected()
    {
        Assert.Throws<InvalidOperationException>(() =>
            RlsTenantContext.CreateSignature(
                Guid.NewGuid(), Roles.Owner, Config("not-a-key")));
    }

    [Fact]
    public void NonHexHmacKeyIsRejected()
    {
        Assert.Throws<InvalidOperationException>(() =>
            RlsTenantContext.CreateSignature(
                Guid.NewGuid(), Roles.Owner, Config(new string('z', 64))));
    }

    [Fact]
    public void RlsSignaturesBindBothRoleAndClinicAndRejectUnknownRoles()
    {
        var clinicId = Guid.NewGuid();
        var owner = RlsTenantContext.CreateSignature(clinicId, Roles.Owner, Config());
        Assert.NotEqual(owner, RlsTenantContext.CreateSignature(clinicId, Roles.Dentist, Config()));
        Assert.NotEqual(owner, RlsTenantContext.CreateSignature(Guid.NewGuid(), Roles.Owner, Config()));
        Assert.Throws<UnauthorizedAccessException>(() =>
            RlsTenantContext.CreateSignature(clinicId, "superuser", Config()));
    }

    [Fact]
    public void InternalTenantResolverCanSignOnlyANonReservedClinic()
    {
        Assert.Matches("^[0-9a-f]{64}$", RlsTenantContext.CreateSignature(
            Guid.NewGuid(), RlsTenantContext.TenantResolverRole, Config()));
        Assert.Throws<UnauthorizedAccessException>(() => RlsTenantContext.CreateSignature(
            Guid.Empty, RlsTenantContext.TenantResolverRole, Config()));
    }
}
