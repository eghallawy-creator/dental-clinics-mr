using Amazon.Runtime;
using Amazon.S3;
using Amazon.S3.Model;
using Microsoft.Extensions.Options;

namespace Dental.Api.Storage;

public sealed class SeaweedS3Options
{
    public bool Enabled { get; set; }
    public string ServiceUrl { get; set; } = "";
    public string Region { get; set; } = "us-east-1";
    public string AccessKey { get; set; } = "";
    public string SecretKey { get; set; } = "";
    public string Bucket { get; set; } = "";
    public long MaxObjectBytes { get; set; } = 100L * 1024 * 1024;
    public bool AllowInsecureHttp { get; set; }

    public bool IsValid(out string error)
    {
        if (!Uri.TryCreate(ServiceUrl, UriKind.Absolute, out var endpoint) ||
            (endpoint.Scheme != Uri.UriSchemeHttps &&
             !(endpoint.Scheme == Uri.UriSchemeHttp && AllowInsecureHttp)) ||
            !string.IsNullOrEmpty(endpoint.UserInfo) || !string.IsNullOrEmpty(endpoint.Query) ||
            !string.IsNullOrEmpty(endpoint.Fragment))
        {
            error = "ObjectStorage:SeaweedS3:ServiceUrl must use HTTPS unless an explicit Development-only HTTP exception is enabled.";
            return false;
        }
        if (string.IsNullOrWhiteSpace(Region) || string.IsNullOrWhiteSpace(AccessKey) ||
            string.IsNullOrWhiteSpace(SecretKey) || string.IsNullOrWhiteSpace(Bucket))
        {
            error = "SeaweedFS S3 region, credentials, and bucket are required when object storage is enabled.";
            return false;
        }
        if (Bucket.Length is < 3 or > 63 || Bucket.Any(c =>
            !(char.IsAsciiLetterLower(c) || char.IsAsciiDigit(c) || c == '-' || c == '.')) ||
            Bucket.StartsWith('.') || Bucket.EndsWith('.') || Bucket.Contains(".."))
        {
            error = "SeaweedFS S3 bucket name is invalid.";
            return false;
        }
        if (MaxObjectBytes is < 1 or > 5_000_000_000L)
        {
            error = "MaxObjectBytes must be between 1 byte and 5 GB for this single-request adapter.";
            return false;
        }
        error = "";
        return true;
    }
}

public interface IClinicObjectStore
{
    Task<string> PutAsync(Guid clinicId, Guid fileId, Stream content, long contentLength,
        string contentType, string sha256Hex, CancellationToken cancellationToken);
    Task<ClinicObjectRead?> GetAsync(Guid clinicId, Guid fileId, CancellationToken cancellationToken);
    Task PromoteAsync(Guid clinicId, Guid fileId, CancellationToken cancellationToken);
    Task<bool> VerifyAsync(Guid clinicId, Guid fileId, long expectedLength, string expectedSha256,
        CancellationToken cancellationToken);
    Task DeleteAsync(Guid clinicId, Guid fileId, CancellationToken cancellationToken);
}

public sealed class ClinicObjectRead : IDisposable
{
    private readonly GetObjectResponse _response;
    internal ClinicObjectRead(GetObjectResponse response)
    {
        _response = response;
        Content = response.ResponseStream;
        ContentLength = response.ContentLength;
        ContentType = response.Headers.ContentType;
    }

    public Stream Content { get; }
    public long ContentLength { get; }
    public string? ContentType { get; }
    public void Dispose() => _response.Dispose();
}

public sealed class SeaweedS3ObjectStore(
    IAmazonS3 client,
    IOptions<SeaweedS3Options> options) : IClinicObjectStore
{
    private readonly SeaweedS3Options _options = options.Value;

    public async Task<string> PutAsync(Guid clinicId, Guid fileId, Stream content,
        long contentLength, string contentType, string sha256Hex,
        CancellationToken cancellationToken)
    {
        var key = BuildKey(clinicId, fileId, quarantined: true);
        if (content is null || !content.CanRead) throw new ArgumentException("Readable content stream required.", nameof(content));
        if (contentLength < 1 || contentLength > _options.MaxObjectBytes)
            throw new ArgumentOutOfRangeException(nameof(contentLength));
        if (string.IsNullOrWhiteSpace(contentType) || contentType.Length > 160 ||
            contentType.Contains('\r') || contentType.Contains('\n'))
            throw new ArgumentException("Invalid media type.", nameof(contentType));
        if (string.IsNullOrWhiteSpace(sha256Hex) || sha256Hex.Length != 64 || !sha256Hex.All(Uri.IsHexDigit))
            throw new ArgumentException("A SHA-256 hex digest is required.", nameof(sha256Hex));

        var request = new PutObjectRequest
        {
            BucketName = _options.Bucket,
            Key = key,
            InputStream = content,
            ContentLength = contentLength,
            ContentType = contentType,
            AutoCloseStream = false
        };
        request.Metadata.Add("sha256", sha256Hex.ToLowerInvariant());
        var response = await client.PutObjectAsync(request, cancellationToken);
        return response.ETag ?? "";
    }

    public async Task<ClinicObjectRead?> GetAsync(Guid clinicId, Guid fileId,
        CancellationToken cancellationToken)
    {
        try
        {
            // Reads are restricted to the clean namespace. Quarantined bytes
            // are never returned by the object-store read contract.
            var response = await client.GetObjectAsync(_options.Bucket,
                BuildKey(clinicId, fileId, quarantined: false), cancellationToken);
            return new ClinicObjectRead(response);
        }
        catch (AmazonS3Exception ex) when (
            ex.StatusCode == System.Net.HttpStatusCode.NotFound ||
            ex.ErrorCode == "NoSuchKey")
        {
            return null;
        }
    }

    public async Task PromoteAsync(Guid clinicId, Guid fileId, CancellationToken cancellationToken)
    {
        var source = BuildKey(clinicId, fileId, quarantined: true);
        var destination = BuildKey(clinicId, fileId, quarantined: false);

        // Promotion is safe to retry: if the destination already exists after
        // an interrupted copy/delete sequence, only finish quarantine cleanup.
        var destinationExists = false;
        try
        {
            await client.GetObjectMetadataAsync(_options.Bucket, destination, cancellationToken);
            destinationExists = true;
        }
        catch (AmazonS3Exception ex) when (
            ex.StatusCode == System.Net.HttpStatusCode.NotFound || ex.ErrorCode == "NoSuchKey")
        {
            // First promotion attempt; destination does not exist yet.
        }

        if (!destinationExists)
        {
            await client.CopyObjectAsync(new CopyObjectRequest
            {
                SourceBucket = _options.Bucket,
                SourceKey = source,
                DestinationBucket = _options.Bucket,
                DestinationKey = destination,
                MetadataDirective = S3MetadataDirective.COPY
            }, cancellationToken);
        }

        await client.DeleteObjectAsync(_options.Bucket, source, cancellationToken);
    }

    public async Task<bool> VerifyAsync(Guid clinicId, Guid fileId, long expectedLength,
        string expectedSha256, CancellationToken cancellationToken)
    {
        if (expectedLength < 1 || string.IsNullOrWhiteSpace(expectedSha256) ||
            expectedSha256.Length != 64 || !expectedSha256.All(Uri.IsHexDigit))
            throw new ArgumentException("Expected object length and SHA-256 are required.");

        using var stored = await GetAsync(clinicId, fileId, cancellationToken);
        if (stored is null || stored.ContentLength != expectedLength)
            return false;

        using var hash = System.Security.Cryptography.IncrementalHash.CreateHash(
            System.Security.Cryptography.HashAlgorithmName.SHA256);
        var buffer = new byte[128 * 1024];
        long total = 0;
        while (true)
        {
            var read = await stored.Content.ReadAsync(buffer.AsMemory(), cancellationToken);
            if (read == 0) break;
            total += read;
            if (total > expectedLength) return false;
            hash.AppendData(buffer, 0, read);
        }

        if (total != expectedLength) return false;
        var actual = hash.GetHashAndReset();
        var expected = Convert.FromHexString(expectedSha256);
        return System.Security.Cryptography.CryptographicOperations.FixedTimeEquals(actual, expected);
    }

    public async Task DeleteAsync(Guid clinicId, Guid fileId,
        CancellationToken cancellationToken)
    {
        await client.DeleteObjectAsync(_options.Bucket, BuildKey(clinicId, fileId, quarantined: true),
            cancellationToken);
        await client.DeleteObjectAsync(_options.Bucket, BuildKey(clinicId, fileId, quarantined: false),
            cancellationToken);
    }

    private static string BuildKey(Guid clinicId, Guid fileId, bool quarantined)
    {
        if (clinicId == Guid.Empty || fileId == Guid.Empty)
            throw new ArgumentException("Clinic and file identifiers must be non-empty UUIDs.");
        var prefix = quarantined ? "quarantine" : "objects";
        return $"{prefix}/clinics/{clinicId:D}/{fileId:D}";
    }
}

public static class SeaweedS3Registration
{
    public static IServiceCollection AddSeaweedS3ObjectStore(
        this IServiceCollection services, IConfiguration configuration, bool isDevelopment)
    {
        var section = configuration.GetSection("ObjectStorage:SeaweedS3");
        services.AddOptions<SeaweedS3Options>()
            .Bind(section)
            .Validate(x => x.IsValid(out _), "Invalid SeaweedFS S3 configuration.")
            .Validate(x => !x.AllowInsecureHttp || isDevelopment,
                "Insecure SeaweedFS HTTP is permitted only in Development.")
            .ValidateOnStart();

        services.AddSingleton<IAmazonS3>(sp =>
        {
            var settings = sp.GetRequiredService<IOptions<SeaweedS3Options>>().Value;
            if (settings.AllowInsecureHttp && !sp.GetRequiredService<IHostEnvironment>().IsDevelopment())
                throw new InvalidOperationException("Insecure SeaweedFS HTTP is Development-only.");
            if (!settings.IsValid(out var error)) throw new InvalidOperationException(error);
            var credentials = new BasicAWSCredentials(settings.AccessKey, settings.SecretKey);
            var config = new AmazonS3Config
            {
                ServiceURL = settings.ServiceUrl.TrimEnd('/'),
                AuthenticationRegion = settings.Region,
                ForcePathStyle = true,
                Timeout = TimeSpan.FromMinutes(2),
                ReadWriteTimeout = TimeSpan.FromMinutes(2),
                MaxErrorRetry = 2
            };
            return new AmazonS3Client(credentials, config);
        });
        services.AddSingleton<IClinicObjectStore, SeaweedS3ObjectStore>();
        return services;
    }
}
