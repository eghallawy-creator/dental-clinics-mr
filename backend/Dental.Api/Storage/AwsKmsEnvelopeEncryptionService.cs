using System.Security.Cryptography;
using System.Text;
using Amazon;
using Amazon.KeyManagementService;
using Amazon.KeyManagementService.Model;
using Microsoft.Extensions.Options;

namespace Dental.Api.Storage;

public sealed class KmsEnvelopeOptions
{
    public bool Enabled { get; set; }
    public string KeyId { get; set; } = "";
    public string Region { get; set; } = "";
    public long MaxPlaintextBytes { get; set; } = 20L * 1024 * 1024;

    public bool IsValid(out string error)
    {
        if (!Enabled || string.IsNullOrWhiteSpace(KeyId) || KeyId.Length > 2048 ||
            string.IsNullOrWhiteSpace(Region) || Region.Length > 64 ||
            MaxPlaintextBytes is < 1 or > 20L * 1024 * 1024)
        {
            error = "KMS envelope encryption requires an enabled key ID, AWS region, and a maximum plaintext size no greater than 20 MiB.";
            return false;
        }
        error = "";
        return true;
    }
}

public sealed record EnvelopeEncryptionMetadata(
    string KeyId, string EncryptedDataKeyBase64, string Algorithm, long CiphertextLength,
    string CiphertextSha256);

public interface IEnvelopeEncryptionService
{
    Task<EnvelopeEncryptionMetadata> EncryptFileAsync(
        string plaintextPath, string ciphertextPath, Guid clinicId, Guid fileId,
        string plaintextSha256, CancellationToken cancellationToken);
    Task DecryptFileAsync(string ciphertextPath, string plaintextPath, Guid clinicId, Guid fileId,
        string plaintextSha256, string encryptedDataKeyBase64, CancellationToken cancellationToken);
}

/// <summary>
/// Per-object AES-256-GCM data encryption. The data key is generated and wrapped
/// by AWS KMS; only the wrapped data key and KMS key identifier are persisted.
/// Plaintext data keys are zeroed after each operation.
/// </summary>
public sealed class AwsKmsEnvelopeEncryptionService(
    IAmazonKeyManagementService kms,
    IOptions<KmsEnvelopeOptions> options) : IEnvelopeEncryptionService
{
    private static readonly byte[] Magic = Encoding.ASCII.GetBytes("DCL1");
    private const int NonceBytes = 12;
    private const int TagBytes = 16;
    private const string AlgorithmName = "AES-256-GCM-DCL1";
    private readonly KmsEnvelopeOptions _options = options.Value;

    public async Task<EnvelopeEncryptionMetadata> EncryptFileAsync(
        string plaintextPath, string ciphertextPath, Guid clinicId, Guid fileId,
        string plaintextSha256, CancellationToken cancellationToken)
    {
        if (!_options.IsValid(out var error)) throw new InvalidOperationException(error);
        if (clinicId == Guid.Empty || fileId == Guid.Empty ||
            (plaintextSha256?.Length != 64) || !plaintextSha256.All(Uri.IsHexDigit))
            throw new ArgumentException("Valid clinic/file UUIDs and plaintext SHA-256 are required.");

        var info = new FileInfo(plaintextPath);
        if (!info.Exists || info.Length < 1 || info.Length > _options.MaxPlaintextBytes)
            throw new InvalidDataException("Plaintext file is missing, empty, or exceeds the KMS envelope size limit.");

        var context = new Dictionary<string, string>
        {
            ["application"] = "dental-clinics-mr",
            ["purpose"] = "clinical-file",
            ["clinic_id"] = clinicId.ToString("D"),
            ["file_id"] = fileId.ToString("D")
        };
        var generated = await kms.GenerateDataKeyAsync(new GenerateDataKeyRequest
        {
            KeyId = _options.KeyId,
            KeySpec = DataKeySpec.AES_256,
            EncryptionContext = context
        }, cancellationToken);

        if (generated.Plaintext is null || generated.CiphertextBlob is null)
            throw new CryptographicException("KMS did not return a complete encrypted data key.");
        var dataKey = generated.Plaintext.ToArray();
        try
        {
            if (dataKey.Length != 32 || generated.CiphertextBlob is null ||
                generated.CiphertextBlob.Length == 0)
                throw new CryptographicException("KMS did not return a valid AES-256 data key.");

            var plaintext = await File.ReadAllBytesAsync(plaintextPath, cancellationToken);
            var ciphertext = new byte[plaintext.Length];
            var nonce = RandomNumberGenerator.GetBytes(NonceBytes);
            var tag = new byte[TagBytes];
            var aad = Encoding.UTF8.GetBytes(
                $"dental-clinics-mr|DCL1|{clinicId:D}|{fileId:D}|{plaintextSha256.ToUpperInvariant()}");

            try
            {
                // Reject a stale or forged digest before encrypting and storing
                // a payload whose authenticated metadata would be incorrect.
                var actualPlaintextDigest = SHA256.HashData(plaintext);
                if (!CryptographicOperations.FixedTimeEquals(
                    actualPlaintextDigest, Convert.FromHexString(plaintextSha256)))
                    throw new CryptographicException("Plaintext clinical file SHA-256 mismatch.");
                using var aes = new AesGcm(dataKey, TagBytes);
                aes.Encrypt(nonce, plaintext, ciphertext, tag, aad);
            }
            finally
            {
                CryptographicOperations.ZeroMemory(plaintext);
            }

            await using (var output = new FileStream(ciphertextPath, FileMode.CreateNew,
                FileAccess.Write, FileShare.None, 128 * 1024,
                FileOptions.Asynchronous | FileOptions.SequentialScan))
            {
                if (!OperatingSystem.IsWindows())
                    File.SetUnixFileMode(ciphertextPath, UnixFileMode.UserRead | UnixFileMode.UserWrite);
                await output.WriteAsync(Magic, cancellationToken);
                await output.WriteAsync(nonce, cancellationToken);
                await output.WriteAsync(tag, cancellationToken);
                await output.WriteAsync(ciphertext, cancellationToken);
                await output.FlushAsync(cancellationToken);
            }

            using var outputHash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
            await using (var encryptedInput = new FileStream(ciphertextPath, FileMode.Open,
                FileAccess.Read, FileShare.Read, 128 * 1024,
                FileOptions.Asynchronous | FileOptions.SequentialScan))
            {
                var hashBuffer = new byte[128 * 1024];
                while (true)
                {
                    var read = await encryptedInput.ReadAsync(hashBuffer.AsMemory(), cancellationToken);
                    if (read == 0) break;
                    outputHash.AppendData(hashBuffer, 0, read);
                }
            }
            var digest = Convert.ToHexString(outputHash.GetHashAndReset());
            return new EnvelopeEncryptionMetadata(
                generated.KeyId ?? _options.KeyId,
                Convert.ToBase64String(generated.CiphertextBlob.ToArray()),
                AlgorithmName, new FileInfo(ciphertextPath).Length, digest);
        }
        finally
        {
            CryptographicOperations.ZeroMemory(dataKey);
        }
    }
    public async Task DecryptFileAsync(string ciphertextPath, string plaintextPath,
        Guid clinicId, Guid fileId, string plaintextSha256, string encryptedDataKeyBase64,
        CancellationToken cancellationToken)
    {
        if (!_options.IsValid(out var error)) throw new InvalidOperationException(error);
        if (clinicId == Guid.Empty || fileId == Guid.Empty ||
            plaintextSha256.Length != 64 || !plaintextSha256.All(Uri.IsHexDigit))
            throw new ArgumentException("Valid clinic/file UUIDs and plaintext SHA-256 are required.");

        if (string.IsNullOrWhiteSpace(encryptedDataKeyBase64) || encryptedDataKeyBase64.Length > 32768)
            throw new ArgumentException("Invalid wrapped data key.", nameof(encryptedDataKeyBase64));
        var encryptedInfo = new FileInfo(ciphertextPath);
        if (!encryptedInfo.Exists || encryptedInfo.Length < Magic.Length + NonceBytes + TagBytes ||
            encryptedInfo.Length > _options.MaxPlaintextBytes + Magic.Length + NonceBytes + TagBytes)
            throw new InvalidDataException("Encrypted clinical object is missing, truncated, or exceeds the configured size limit.");
        var wrappedKey = Convert.FromBase64String(encryptedDataKeyBase64);
        var context = new Dictionary<string, string>
        {
            ["application"] = "dental-clinics-mr",
            ["purpose"] = "clinical-file",
            ["clinic_id"] = clinicId.ToString("D"),
            ["file_id"] = fileId.ToString("D")
        };
        var decryptedKey = await kms.DecryptAsync(new DecryptRequest
        {
            CiphertextBlob = new MemoryStream(wrappedKey, writable: false),
            EncryptionContext = context
        }, cancellationToken);

        if (decryptedKey.Plaintext is null)
            throw new CryptographicException("KMS did not return a plaintext data key.");
        var dataKey = decryptedKey.Plaintext.ToArray();
        try
        {
            if (dataKey.Length != 32)
                throw new CryptographicException("KMS returned an invalid AES-256 data key.");
            var encrypted = await File.ReadAllBytesAsync(ciphertextPath, cancellationToken);
            if (encrypted.Length < Magic.Length + NonceBytes + TagBytes ||
                !encrypted.AsSpan(0, Magic.Length).SequenceEqual(Magic))
                throw new InvalidDataException("Unknown or truncated encrypted clinical object format.");

            var nonceOffset = Magic.Length;
            var tagOffset = nonceOffset + NonceBytes;
            var cipherOffset = tagOffset + TagBytes;
            var nonce = encrypted.AsSpan(nonceOffset, NonceBytes).ToArray();
            var tag = encrypted.AsSpan(tagOffset, TagBytes).ToArray();
            var cipher = encrypted.AsSpan(cipherOffset).ToArray();
            var plaintext = new byte[cipher.Length];
            var aad = Encoding.UTF8.GetBytes(
                $"dental-clinics-mr|DCL1|{clinicId:D}|{fileId:D}|{plaintextSha256.ToUpperInvariant()}");
            var outputCreated = false;
            try
            {
                using var aes = new AesGcm(dataKey, TagBytes);
                aes.Decrypt(nonce, cipher, tag, plaintext, aad);
                var actual = Convert.ToHexString(SHA256.HashData(plaintext));
                if (!CryptographicOperations.FixedTimeEquals(
                    Convert.FromHexString(actual), Convert.FromHexString(plaintextSha256)))
                    throw new CryptographicException("Decrypted clinical file SHA-256 mismatch.");

                // CreateNew ensures that an existing path cannot be overwritten.
                // Track ownership so cleanup never deletes a pre-existing file.
                await using var output = new FileStream(plaintextPath, FileMode.CreateNew,
                    FileAccess.Write, FileShare.None, 128 * 1024,
                    FileOptions.Asynchronous | FileOptions.SequentialScan);
                outputCreated = true;
                if (!OperatingSystem.IsWindows())
                    File.SetUnixFileMode(plaintextPath, UnixFileMode.UserRead | UnixFileMode.UserWrite);
                await output.WriteAsync(plaintext, cancellationToken);
                await output.FlushAsync(cancellationToken);
            }
            catch
            {
                if (outputCreated)
                {
                    // Only delete a partial artifact created by this invocation.
                    try { File.Delete(plaintextPath); }
                    catch { /* host-level secure temp cleanup is required if deletion fails */ }
                }
                throw;
            }
            finally
            {
                CryptographicOperations.ZeroMemory(plaintext);
            }
        }
        finally
        {
            CryptographicOperations.ZeroMemory(dataKey);
        }
    }

}
