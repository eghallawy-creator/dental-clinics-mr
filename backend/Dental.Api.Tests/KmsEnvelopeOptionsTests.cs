using Dental.Api.Storage;
using Xunit;

namespace Dental.Api.Tests;

public sealed class KmsEnvelopeOptionsTests
{
    private static KmsEnvelopeOptions Valid() => new()
    {
        Enabled = true,
        KeyId = "arn:aws:kms:us-east-1:111122223333:key/12345678-1234-1234-1234-123456789abc",
        Region = "us-east-1",
        MaxPlaintextBytes = 20L * 1024 * 1024
    };

    [Fact]
    public void ValidConfiguration_IsAccepted()
    {
        Assert.True(Valid().IsValid(out var error), error);
    }

    [Fact]
    public void DisabledEncryption_IsRejected()
    {
        var options = Valid();
        options.Enabled = false;
        Assert.False(options.IsValid(out _));
    }

    [Theory]
    [InlineData("")]
    [InlineData(" ")]
    public void MissingKeyId_IsRejected(string keyId)
    {
        var options = Valid();
        options.KeyId = keyId;
        Assert.False(options.IsValid(out _));
    }

    [Fact]
    public void MissingRegion_IsRejected()
    {
        var options = Valid();
        options.Region = "";
        Assert.False(options.IsValid(out _));
    }

    [Theory]
    [InlineData(0L)]
    [InlineData(-1L)]
    [InlineData(20L * 1024 * 1024 + 1)]
    public void UnsafePlaintextSize_IsRejected(long maxBytes)
    {
        var options = Valid();
        options.MaxPlaintextBytes = maxBytes;
        Assert.False(options.IsValid(out _));
    }
}
