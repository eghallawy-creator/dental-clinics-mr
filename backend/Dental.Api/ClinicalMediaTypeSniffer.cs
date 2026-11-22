namespace Dental.Api;

/// <summary>
/// Checks file signatures for the small allowlist accepted by the synthetic upload route.
/// Declared Content-Type is not trusted as proof of the actual file format.
/// </summary>
public static class ClinicalMediaTypeSniffer
{
    public static bool Matches(ReadOnlySpan<byte> header, string mediaType)
    {
        if (mediaType.Equals("application/pdf", StringComparison.OrdinalIgnoreCase))
            return header.Length >= 5 && header[..5].SequenceEqual("%PDF-"u8);

        if (mediaType.Equals("image/png", StringComparison.OrdinalIgnoreCase))
            return header.Length >= 8 &&
                header[..8].SequenceEqual(new byte[] { 0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A });

        if (mediaType.Equals("image/jpeg", StringComparison.OrdinalIgnoreCase))
            return header.Length >= 3 && header[0] == 0xFF && header[1] == 0xD8 && header[2] == 0xFF;

        if (mediaType.Equals("application/dicom", StringComparison.OrdinalIgnoreCase))
            return header.Length >= 132 && header.Slice(128, 4).SequenceEqual("DICM"u8);

        return false;
    }
}
