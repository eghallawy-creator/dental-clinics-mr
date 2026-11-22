using Amazon.Runtime;
using Amazon.S3;
using Amazon.S3.Model;
using System.Net;
using System.Security.Cryptography;

namespace Dental.Api;

public interface IMedicalObjectStore
{
    bool IsConfigured { get; }
    Task PutAsync(string objectKey, byte[] content, string contentType, CancellationToken cancellationToken);
    Task PutStreamAsync(string objectKey, Stream content, long contentLength, string contentType, CancellationToken cancellationToken);
    Task<byte[]> GetAsync(string objectKey, CancellationToken cancellationToken);
    Task DeleteAsync(string objectKey, CancellationToken cancellationToken);
}

public sealed class MedicalObjectStorageOptions
{
    public bool Enabled { get; set; }
    public string Endpoint { get; set; } = "";
    public string Region { get; set; } = "us-east-1";
    public string Bucket { get; set; } = "";
    public string AccessKey { get; set; } = "";
    public string SecretKey { get; set; } = "";
    public string EncryptionMode { get; set; } = "SSE-S3";
    public string KmsKeyId { get; set; } = "";
    public string TusStagingPath { get; set; } = "";
    // This is an operator attestation, not an automatic cryptographic measurement.
    // Production deployment must mount this path on a verified encrypted volume.
    public bool TusStagingVolumeEncrypted { get; set; }
}

public static class MedicalObjectStoreFactory
{
    public static IMedicalObjectStore Create(IConfiguration configuration, IHostEnvironment environment)
    {
        var options = configuration.GetSection("MedicalStorage").Get<MedicalObjectStorageOptions>()
            ?? new MedicalObjectStorageOptions();

        if (!options.Enabled)
            return new DisabledMedicalObjectStore();

        if (!Uri.TryCreate(options.Endpoint, UriKind.Absolute, out var endpoint) ||
            endpoint.UserInfo.Length != 0 || endpoint.Query.Length != 0 || endpoint.Fragment.Length != 0)
            throw new InvalidOperationException("MedicalStorage:Endpoint must be an absolute S3 endpoint without credentials or query parameters.");

        var localDevelopmentHost = endpoint.Host.Equals("localhost", StringComparison.OrdinalIgnoreCase) ||
                                   endpoint.Host.Equals("127.0.0.1", StringComparison.Ordinal) ||
                                   endpoint.Host.Equals("::1", StringComparison.Ordinal) ||
                                   endpoint.Host.Equals("seaweedfs", StringComparison.OrdinalIgnoreCase);
        if (endpoint.Scheme != Uri.UriSchemeHttps &&
            !(environment.IsDevelopment() && endpoint.Scheme == Uri.UriSchemeHttp && localDevelopmentHost))
            throw new InvalidOperationException("Medical object storage requires HTTPS outside Development; HTTP is restricted to the local SeaweedFS lab.");

        if (string.IsNullOrWhiteSpace(options.Region) ||
            string.IsNullOrWhiteSpace(options.Bucket) ||
            string.IsNullOrWhiteSpace(options.AccessKey) ||
            string.IsNullOrWhiteSpace(options.SecretKey))
            throw new InvalidOperationException("Medical object storage is enabled but its region, bucket, or backend credentials are missing.");

        if (options.EncryptionMode is not ("SSE-S3" or "SSE-KMS"))
            throw new InvalidOperationException("MedicalStorage:EncryptionMode must be SSE-S3 or SSE-KMS.");
        if (!environment.IsDevelopment() && options.EncryptionMode != "SSE-KMS")
            throw new InvalidOperationException("Production medical object storage requires SSE-KMS with a managed key.");
        if (options.EncryptionMode == "SSE-KMS" &&
            (string.IsNullOrWhiteSpace(options.KmsKeyId) ||
             options.KmsKeyId.Length > 256 ||
             options.KmsKeyId.Any(char.IsControl) ||
             !string.Equals(options.KmsKeyId, options.KmsKeyId.Trim(), StringComparison.Ordinal)))
            throw new InvalidOperationException("MedicalStorage:KmsKeyId must identify the managed SSE-KMS key.");

        if (string.IsNullOrWhiteSpace(options.TusStagingPath))
            throw new InvalidOperationException("MedicalStorage:TusStagingPath is required when private medical storage is enabled.");
        if (!environment.IsDevelopment() && !options.TusStagingVolumeEncrypted)
            throw new InvalidOperationException("Production resumable-upload staging must be mounted on an encrypted volume and explicitly attested with TusStagingVolumeEncrypted=true.");

        if (options.Bucket.Length is < 3 or > 63 ||
            (!char.IsAsciiLetterLower(options.Bucket[0]) && !char.IsAsciiDigit(options.Bucket[0])) ||
            (!char.IsAsciiLetterLower(options.Bucket[^1]) && !char.IsAsciiDigit(options.Bucket[^1])) ||
            options.Bucket.Contains("..", StringComparison.Ordinal) ||
            IPAddress.TryParse(options.Bucket, out _) ||
            !options.Bucket.All(c => char.IsAsciiLetterLower(c) || char.IsAsciiDigit(c) || c is '-' or '.'))
            throw new InvalidOperationException("MedicalStorage:Bucket is not a valid lower-case S3 bucket name.");

        var clientConfig = new AmazonS3Config
        {
            ServiceURL = endpoint.ToString().TrimEnd('/'),
            ForcePathStyle = true,
            UseHttp = endpoint.Scheme == Uri.UriSchemeHttp,
            AuthenticationRegion = options.Region
        };
        var credentials = new BasicAWSCredentials(options.AccessKey, options.SecretKey);
        var client = new AmazonS3Client(credentials, clientConfig);
        return new SeaweedS3ObjectStore(client, options.Bucket, options.EncryptionMode, options.KmsKeyId);
    }
}

public sealed class DisabledMedicalObjectStore : IMedicalObjectStore
{
    public bool IsConfigured => false;

    public Task PutAsync(string objectKey, byte[] content, string contentType, CancellationToken cancellationToken) =>
        throw new InvalidOperationException("Medical object storage is not configured.");

    public Task PutStreamAsync(string objectKey, Stream content, long contentLength, string contentType, CancellationToken cancellationToken) =>
        throw new InvalidOperationException("Medical object storage is not configured.");

    public Task<byte[]> GetAsync(string objectKey, CancellationToken cancellationToken) =>
        throw new InvalidOperationException("Medical object storage is not configured.");

    public Task DeleteAsync(string objectKey, CancellationToken cancellationToken) =>
        throw new InvalidOperationException("Medical object storage is not configured.");
}

public sealed class SeaweedS3ObjectStore(
    IAmazonS3 client,
    string bucket,
    string encryptionMode = "SSE-S3",
    string kmsKeyId = "") : IMedicalObjectStore, IDisposable
{
    private const string ObjectKeyPrefix = "medical-files/";
    private bool UsesKms => encryptionMode == "SSE-KMS";
    private ServerSideEncryptionMethod ExpectedEncryption =>
        UsesKms ? ServerSideEncryptionMethod.AWSKMS : ServerSideEncryptionMethod.AES256;

    public bool IsConfigured => true;

    public static bool IsValidObjectKey(string? objectKey)
    {
        if (objectKey is null || !objectKey.StartsWith(ObjectKeyPrefix, StringComparison.Ordinal))
            return false;
        var suffix = objectKey[ObjectKeyPrefix.Length..];
        return suffix.Length == 32 &&
               Guid.TryParseExact(suffix, "N", out var id) &&
               string.Equals(id.ToString("N"), suffix, StringComparison.Ordinal);
    }

    private static void ValidateObjectKey(string objectKey)
    {
        if (!IsValidObjectKey(objectKey))
            throw new ArgumentException("Invalid server-generated medical object key.", nameof(objectKey));
    }

    private void ApplyEncryption(PutObjectRequest request)
    {
        request.ServerSideEncryptionMethod = ExpectedEncryption;
        if (UsesKms)
            request.ServerSideEncryptionKeyManagementServiceKeyId = kmsKeyId;
    }

    private void VerifyEncryption(ServerSideEncryptionMethod? method, string? returnedKeyId)
    {
        if (!string.Equals(method?.Value, ExpectedEncryption.Value, StringComparison.Ordinal))
            throw new InvalidDataException($"Stored medical object encryption does not match configured {encryptionMode}.");
        if (UsesKms && !string.Equals(returnedKeyId, kmsKeyId, StringComparison.Ordinal))
            throw new InvalidDataException("Stored medical object was not encrypted with the configured managed KMS key.");
    }

    public async Task PutAsync(
        string objectKey, byte[] content, string contentType, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(content);
        await using var stream = new MemoryStream(content, writable: false);
        await PutStreamAsync(objectKey, stream, content.LongLength, contentType, cancellationToken);
    }

    public async Task PutStreamAsync(
        string objectKey,
        Stream content,
        long contentLength,
        string contentType,
        CancellationToken cancellationToken)
    {
        ValidateObjectKey(objectKey);
        ArgumentNullException.ThrowIfNull(content);
        if (!content.CanRead || contentLength is < 1 or > MedicalFileEndpoints.MaxFileBytes)
            throw new InvalidDataException("Medical object stream length is outside the permitted range.");

        var request = new PutObjectRequest
        {
            BucketName = bucket,
            Key = objectKey,
            InputStream = content,
            ContentLength = contentLength,
            ContentType = contentType,
            AutoCloseStream = false,
            AutoResetStreamPosition = true
        };
        ApplyEncryption(request);

        var putResponse = await client.PutObjectAsync(request, cancellationToken);
        VerifyEncryption(
            putResponse.ServerSideEncryptionMethod,
            putResponse.ServerSideEncryptionKeyManagementServiceKeyId);
    }

    public async Task<byte[]> GetAsync(string objectKey, CancellationToken cancellationToken)
    {
        ValidateObjectKey(objectKey);
        using var response = await client.GetObjectAsync(new GetObjectRequest
        {
            BucketName = bucket,
            Key = objectKey
        }, cancellationToken);
        VerifyEncryption(
            response.ServerSideEncryptionMethod,
            response.ServerSideEncryptionKeyManagementServiceKeyId);

        await using var output = new MemoryStream(0, writable: true, publiclyVisible: true);
        var buffer = new byte[64 * 1024];
        try
        {
            long total = 0;
            while (true)
            {
                var read = await response.ResponseStream.ReadAsync(buffer.AsMemory(), cancellationToken);
                if (read == 0) break;
                total += read;
                if (total > MedicalFileEndpoints.MaxFileBytes)
                    throw new InvalidDataException("Stored medical object exceeds the permitted size.");
                await output.WriteAsync(buffer.AsMemory(0, read), cancellationToken);
            }
            return output.ToArray();
        }
        finally
        {
            CryptographicOperations.ZeroMemory(buffer);
            if (output.TryGetBuffer(out var internalBuffer))
                CryptographicOperations.ZeroMemory(internalBuffer.AsSpan());
        }
    }

    public Task DeleteAsync(string objectKey, CancellationToken cancellationToken)
    {
        ValidateObjectKey(objectKey);
        return client.DeleteObjectAsync(new DeleteObjectRequest
        {
            BucketName = bucket,
            Key = objectKey
        }, cancellationToken);
    }

    public void Dispose() => client.Dispose();
}
