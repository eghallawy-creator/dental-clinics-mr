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
        return new SeaweedS3ObjectStore(client, options.Bucket);
    }
}

public sealed class DisabledMedicalObjectStore : IMedicalObjectStore
{
    public bool IsConfigured => false;

    public Task PutAsync(string objectKey, byte[] content, string contentType, CancellationToken cancellationToken) =>
        throw new InvalidOperationException("Medical object storage is not configured.");

    public Task<byte[]> GetAsync(string objectKey, CancellationToken cancellationToken) =>
        throw new InvalidOperationException("Medical object storage is not configured.");

    public Task DeleteAsync(string objectKey, CancellationToken cancellationToken) =>
        throw new InvalidOperationException("Medical object storage is not configured.");
}

public sealed class SeaweedS3ObjectStore(IAmazonS3 client, string bucket) : IMedicalObjectStore, IDisposable
{
    private const string ObjectKeyPrefix = "medical-files/";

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

    public async Task PutAsync(
        string objectKey, byte[] content, string contentType, CancellationToken cancellationToken)
    {
        ValidateObjectKey(objectKey);

        await using var stream = new MemoryStream(content, writable: false);
        var request = new PutObjectRequest
        {
            BucketName = bucket,
            Key = objectKey,
            InputStream = stream,
            ContentType = contentType,
            AutoCloseStream = false,
            ServerSideEncryptionMethod = ServerSideEncryptionMethod.AES256
        };
        var putResponse = await client.PutObjectAsync(request, cancellationToken);
        if (putResponse.ServerSideEncryptionMethod != ServerSideEncryptionMethod.AES256)
            throw new InvalidOperationException("S3 did not confirm SSE-S3 AES256 for the medical object.");
    }

    public async Task<byte[]> GetAsync(string objectKey, CancellationToken cancellationToken)
    {
        ValidateObjectKey(objectKey);
        using var response = await client.GetObjectAsync(new GetObjectRequest
        {
            BucketName = bucket,
            Key = objectKey
        }, cancellationToken);
        if (response.ServerSideEncryptionMethod != ServerSideEncryptionMethod.AES256)
            throw new InvalidDataException("Stored medical object is not confirmed as SSE-S3 AES256 encrypted.");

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
