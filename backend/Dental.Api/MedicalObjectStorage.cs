using Amazon.Runtime;
using Amazon.S3;
using Amazon.S3.Model;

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

        if (endpoint.Scheme != Uri.UriSchemeHttps &&
            !(environment.IsDevelopment() && endpoint.Scheme == Uri.UriSchemeHttp))
            throw new InvalidOperationException("Medical object storage requires HTTPS outside Development.");

        if (string.IsNullOrWhiteSpace(options.Region) ||
            string.IsNullOrWhiteSpace(options.Bucket) ||
            string.IsNullOrWhiteSpace(options.AccessKey) ||
            string.IsNullOrWhiteSpace(options.SecretKey))
            throw new InvalidOperationException("Medical object storage is enabled but its region, bucket, or backend credentials are missing.");

        if (options.Bucket.Length is < 3 or > 63 ||
            !options.Bucket.All(c => char.IsAsciiLetterLower(c) || char.IsAsciiDigit(c) || c is '-' or '.'))
            throw new InvalidOperationException("MedicalStorage:Bucket is not a valid lower-case S3 bucket name.");

        var clientConfig = new AmazonS3Config
        {
            ServiceURL = endpoint.ToString().TrimEnd('/'),
            ForcePathStyle = true,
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
    public bool IsConfigured => true;

    public async Task PutAsync(
        string objectKey, byte[] content, string contentType, CancellationToken cancellationToken)
    {
        if (string.IsNullOrWhiteSpace(objectKey) || objectKey.StartsWith('/') || objectKey.Contains(".."))
            throw new ArgumentException("Invalid server-generated object key.", nameof(objectKey));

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
        await client.PutObjectAsync(request, cancellationToken);
    }

    public async Task<byte[]> GetAsync(string objectKey, CancellationToken cancellationToken)
    {
        using var response = await client.GetObjectAsync(new GetObjectRequest
        {
            BucketName = bucket,
            Key = objectKey
        }, cancellationToken);

        await using var output = new MemoryStream();
        var buffer = new byte[64 * 1024];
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

    public Task DeleteAsync(string objectKey, CancellationToken cancellationToken) =>
        client.DeleteObjectAsync(new DeleteObjectRequest
        {
            BucketName = bucket,
            Key = objectKey
        }, cancellationToken);

    public void Dispose() => client.Dispose();
}
