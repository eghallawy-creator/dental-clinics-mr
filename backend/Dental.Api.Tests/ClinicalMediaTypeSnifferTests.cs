using Dental.Api;
using Xunit;

namespace Dental.Api.Tests;

public sealed class ClinicalMediaTypeSnifferTests
{
    [Theory]
    [InlineData("application/pdf", "%PDF-1.7")]
    [InlineData("image/jpeg", "")]
    public void RejectsInvalidOrMismatchedSignatures(string mediaType, string ignored)
    {
        Assert.False(ClinicalMediaTypeSniffer.Matches(new byte[] { 0x00, 0x01, 0x02 }, mediaType));
    }

    [Fact]
    public void AcceptsPdfSignature()
    {
        Assert.True(ClinicalMediaTypeSniffer.Matches("%PDF-1.7"u8, "application/pdf"));
    }

    [Fact]
    public void AcceptsPngSignature()
    {
        byte[] header = { 0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A };
        Assert.True(ClinicalMediaTypeSniffer.Matches(header, "image/png"));
    }

    [Fact]
    public void AcceptsJpegSignature()
    {
        byte[] header = { 0xFF, 0xD8, 0xFF, 0xE0 };
        Assert.True(ClinicalMediaTypeSniffer.Matches(header, "image/jpeg"));
    }

    [Fact]
    public void AcceptsDicomPreamble()
    {
        byte[] header = new byte[132];
        "DICM"u8.CopyTo(header.AsSpan(128));
        Assert.True(ClinicalMediaTypeSniffer.Matches(header, "application/dicom"));
    }

    [Fact]
    public void RejectsDeclaredPngWithPdfBytes()
    {
        Assert.False(ClinicalMediaTypeSniffer.Matches("%PDF-1.7"u8, "image/png"));
    }
}
