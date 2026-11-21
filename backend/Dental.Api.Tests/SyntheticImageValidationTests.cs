using Dental.Api;
using Xunit;

namespace Dental.Api.Tests;

public sealed class SyntheticImageValidationTests
{
    // Generated 24x24 geometric pattern; not derived from an actual patient.
    private const string TestPng =
        "iVBORw0KGgoAAAANSUhEUgAAABgAAAAYCAIAAABvFaqvAAAAOElEQVR4nGN49OoLVRDDCDFIrn8BHH3aHwlHuMRHokHEaEYWH4kGDb5YG3wGUYKGsUEAHA0bzE4TNDUAAAAASUVORK5CYII=";

    [Fact]
    public void AcceptsOnlySmallPngFixtureAndReturnsStableHash()
    {
        var payload = new CreateSyntheticImage(Guid.NewGuid(),
            "image/png",TestPng,SyntheticImageEndpoints.DemoCaption);
        Assert.True(SyntheticImageEndpoints.TryPrepare(payload,out var bytes,out var hash));
        Assert.True(bytes.Length > 45);
        Assert.Equal(64,hash.Length);
        Assert.True(SyntheticImageEndpoints.TryPrepare(payload,out var repeated,out var repeatedHash));
        Assert.Equal(bytes,repeated);
        Assert.Equal(hash,repeatedHash);
    }

    [Fact]
    public void RejectsInvalidUuidMimeBase64DimensionsAndSize()
    {
        var good = new CreateSyntheticImage(Guid.NewGuid(),"image/png",TestPng,
            SyntheticImageEndpoints.DemoCaption);
        Assert.False(SyntheticImageEndpoints.TryPrepare(good with {OperationId=Guid.Empty},
            out _,out _));
        Assert.False(SyntheticImageEndpoints.TryPrepare(good with {MimeType="image/svg+xml"},
            out _,out _));
        Assert.False(SyntheticImageEndpoints.TryPrepare(good with {Base64Data="%%not-base64"},
            out _,out _));
        Assert.False(SyntheticImageEndpoints.TryPrepare(good with {Caption="REAL PATIENT PHOTO"},
            out _,out _));
        Assert.False(SyntheticImageEndpoints.TryPrepare(good with {Caption=new string('x',121)},
            out _,out _));
        var fake = Convert.FromBase64String(TestPng);
        fake[0]=0;
        Assert.False(SyntheticImageEndpoints.TryPrepare(
            good with {Base64Data=Convert.ToBase64String(fake)},out _,out _));
        fake=Convert.FromBase64String(TestPng);
        // Even a byte change that preserves PNG magic and dimensions must be rejected.
        fake[40]^=1;
        Assert.False(SyntheticImageEndpoints.TryPrepare(
            good with {Base64Data=Convert.ToBase64String(fake)},out _,out _));
        fake=Convert.FromBase64String(TestPng);
        // Width at IHDR offset 16; zero is invalid.
        fake[16]=0;fake[17]=0;fake[18]=0;fake[19]=0;
        Assert.False(SyntheticImageEndpoints.TryPrepare(
            good with {Base64Data=Convert.ToBase64String(fake)},out _,out _));
        Assert.False(SyntheticImageEndpoints.TryPrepare(good with {
            Base64Data=Convert.ToBase64String(new byte[SyntheticImageEndpoints.MaxImageBytes+1])},
            out _,out _));
    }
}
