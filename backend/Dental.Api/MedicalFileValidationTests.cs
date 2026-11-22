using Dental.Api;
using Xunit;

namespace Dental.Api.Tests;

public sealed class MedicalFileValidationTests
{
    [Fact]
    public void DetectsSupportedSignaturesWithoutTrustingTheHeader()
    {
        Assert.True(MedicalFileEndpoints.TryDetectContentType(
            [137, 80, 78, 71, 13, 10, 26, 10], out var png));
        Assert.Equal("image/png", png);

        Assert.True(MedicalFileEndpoints.TryDetectContentType(
            [0xff, 0xd8, 0xff, 0x00], out var jpeg));
        Assert.Equal("image/jpeg", jpeg);

        Assert.True(MedicalFileEndpoints.TryDetectContentType(
            "%PDF-1.7"u8, out var pdf));
        Assert.Equal("application/pdf", pdf);

        var dicom = new byte[132];
        "DICM"u8.CopyTo(dicom.AsSpan(128));
        Assert.True(MedicalFileEndpoints.TryDetectContentType(dicom, out var dcm));
        Assert.Equal("application/dicom", dcm);
    }

    [Fact]
    public void RejectsUnknownOrTruncatedSignatures()
    {
        Assert.False(MedicalFileEndpoints.TryDetectContentType([], out _));
        Assert.False(MedicalFileEndpoints.TryDetectContentType("NOT A FILE"u8, out _));
        Assert.False(MedicalFileEndpoints.TryDetectContentType(new byte[131], out _));
    }

    [Theory]
    [InlineData("xray.png", "xray.png")]
    [InlineData(@"C:\\private\\patient\\xray.png", "xray.png")]
    [InlineData("../report.pdf", "report.pdf")]
    [InlineData("", null)]
    [InlineData("..", null)]
    [InlineData("folder/", null)]
    public void NormalizesFileNamesWithoutAllowingPaths(string input, string? expected)
    {
        Assert.Equal(expected, MedicalFileEndpoints.NormalizeFileName(input));
    }

    [Fact]
    public void RejectsOverlongAndControlCharacterNames()
    {
        Assert.Null(MedicalFileEndpoints.NormalizeFileName(new string('x', 181)));
        Assert.Equal("report.pdf", MedicalFileEndpoints.NormalizeFileName("report\n.pdf"));
    }
}
