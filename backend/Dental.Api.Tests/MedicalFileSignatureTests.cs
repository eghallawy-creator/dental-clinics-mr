using Dental.Api;
using Xunit;

namespace Dental.Api.Tests;

public sealed class MedicalFileSignatureTests
{
    [Theory]
    [InlineData("scan.png", "image/png", true)]
    [InlineData("scan.PNG", "image/png", true)]
    [InlineData("scan.jpg", "image/jpeg", true)]
    [InlineData("scan.jpeg", "image/jpeg", true)]
    [InlineData("scan.pdf", "application/pdf", true)]
    [InlineData("scan.dcm", "application/dicom", true)]
    [InlineData("scan.dicom", "application/dicom", true)]
    [InlineData("scan.exe", "image/png", false)]
    [InlineData("scan.jpg", "image/png", false)]
    [InlineData("scan.pdf", "application/dicom", false)]
    [InlineData("scan.jfif", "image/jpeg", false)]
    [InlineData("scan", "application/pdf", false)]
    public void FileNameExtensionMustMatchDetectedMediaType(
        string fileName, string contentType, bool expected)
    {
        Assert.Equal(expected, MedicalFileEndpoints.IsCompatibleFileName(fileName, contentType));
    }

    [Fact]
    public void DetectsSupportedFileSignatures()
    {
        Assert.True(MedicalFileEndpoints.TryDetectContentType(
            [137, 80, 78, 71, 13, 10, 26, 10], out var png));
        Assert.Equal("image/png", png);

        Assert.True(MedicalFileEndpoints.TryDetectContentType(
            [0xff, 0xd8, 0xff], out var jpeg));
        Assert.Equal("image/jpeg", jpeg);

        Assert.True(MedicalFileEndpoints.TryDetectContentType(
            "%PDF-"u8, out var pdf));
        Assert.Equal("application/pdf", pdf);

        var dicomBytes = new byte[132];
        "DICM"u8.CopyTo(dicomBytes.AsSpan(128));
        Assert.True(MedicalFileEndpoints.TryDetectContentType(dicomBytes, out var dicom));
        Assert.Equal("application/dicom", dicom);
    }

    [Fact]
    public void RejectsUnknownFileSignatures()
    {
        Assert.False(MedicalFileEndpoints.TryDetectContentType(
            "not-a-medical-file"u8, out _));
    }
}
