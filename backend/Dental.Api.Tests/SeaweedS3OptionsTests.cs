using Dental.Api.Storage;
using Xunit;

namespace Dental.Api.Tests;

public sealed class SeaweedS3OptionsTests
{
    private static SeaweedS3Options Valid() => new()
    {
        Enabled = true,
        ServiceUrl = "https://objects.example.test",
        Region = "us-east-1",
        AccessKey = "synthetic-access-key",
        SecretKey = "synthetic-secret-key-not-for-production",
        Bucket = "dental-clinic-files",
        MaxObjectBytes = 1024 * 1024
    };

    [Fact]
    public void ValidHttpsConfiguration_IsAccepted()
    {
        Assert.True(Valid().IsValid(out var error), error);
    }

    [Theory]
    [InlineData("http://objects.example.test")]
    [InlineData("ftp://objects.example.test")]
    [InlineData("not-a-url")]
    public void NonTlsRemoteOrInvalidEndpoint_IsRejected(string endpoint)
    {
        var options = Valid();
        options.ServiceUrl = endpoint;

        Assert.False(options.IsValid(out _));
    }

    [Fact]
    public void LoopbackHttpWithoutExplicitFlag_IsRejected()
    {
        var options = Valid();
        options.ServiceUrl = "http://127.0.0.1:8333";

        Assert.False(options.IsValid(out _));
    }

    [Fact]
    public void LoopbackHttp_IsAllowedForLocalDevelopmentLab()
    {
        var options = Valid();
        options.ServiceUrl = "http://127.0.0.1:8333";
        options.AllowInsecureHttp = true;

        Assert.True(options.IsValid(out var error), error);
    }

    [Fact]
    public void ExplicitInsecureHttpFlag_AllowsContainerDnsForDevelopment()
    {
        var options = Valid();
        options.ServiceUrl = "http://seaweed-s3:8333";
        options.AllowInsecureHttp = true;

        Assert.True(options.IsValid(out var error), error);
    }

    [Fact]
    public void EndpointEmbeddedCredentials_AreRejected()
    {
        var options = Valid();
        options.ServiceUrl = "https://user:password@objects.example.test";

        Assert.False(options.IsValid(out _));
    }

    [Theory]
    [InlineData("bad_bucket")]
    [InlineData("-starts-with-hyphen")]
    [InlineData("has..double-dot")]
    [InlineData("UPPERCASE")]
    public void InvalidBucketNames_AreRejected(string bucket)
    {
        var options = Valid();
        options.Bucket = bucket;

        Assert.False(options.IsValid(out _));
    }

    [Fact]
    public void ObjectLimitAboveSinglePutLimit_IsRejected()
    {
        var options = Valid();
        options.MaxObjectBytes = 5_000_000_000L + 1;

        Assert.False(options.IsValid(out _));
    }

    [Fact]
    public void MissingSecret_IsRejected()
    {
        var options = Valid();
        options.SecretKey = "";

        Assert.False(options.IsValid(out _));
    }
}
