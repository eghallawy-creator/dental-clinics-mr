using System.Net;
using System.Security.Claims;
using System.Security.Cryptography;
using System.Text;
using Microsoft.EntityFrameworkCore;
using tusdotnet;
using tusdotnet.FileLocks;
using tusdotnet.Interfaces;
using tusdotnet.Models;
using tusdotnet.Models.Configuration;
using tusdotnet.Models.Expiration;
using tusdotnet.Stores;

namespace Dental.Api;

public sealed record FinalizeMedicalTusUploadRequest(Guid OperationId);

public static class MedicalTusUploadEndpoints
{
    private static readonly string[] RequiredMetadataKeys =
    [
        "clinicId", "patientId", "actorId", "operationId", "filename", "contentType", "sha256"
    ];

    private sealed record UploadMetadata(
        Guid ClinicId,
        Guid PatientId,
        Guid ActorId,
        Guid OperationId,
        string FileName,
        string ContentType,
        string Sha256Hex);

    public static void ValidateStagingConfiguration(IConfiguration configuration, IWebHostEnvironment environment)
    {
        var options = configuration.GetSection("MedicalStorage").Get<MedicalObjectStorageOptions>()
            ?? new MedicalObjectStorageOptions();
        if (options.Enabled)
            _ = PrepareStagingRoot(configuration, environment);
    }

    public static IEndpointRouteBuilder MapMedicalTusUploads(this IEndpointRouteBuilder endpoints)
    {
        var configured = endpoints.ServiceProvider.GetRequiredService<IConfiguration>()
            .GetSection("MedicalStorage").Get<MedicalObjectStorageOptions>()
            ?? new MedicalObjectStorageOptions();
        if (!configured.Enabled)
            return endpoints;

        endpoints.MapTus(
            "/api/v1/patients/{patientId:guid}/medical-file-uploads",
            httpContext =>
            {
                var root = PrepareStagingRoot(
                    httpContext.RequestServices.GetRequiredService<IConfiguration>(),
                    httpContext.RequestServices.GetRequiredService<IWebHostEnvironment>());
                var store = new TusDiskStore(Path.Combine(root, "uploads"));
                var locks = new DiskFileLockProvider(Path.Combine(root, "locks"));

                return Task.FromResult(new DefaultTusConfiguration
                {
                    Store = store,
                    FileLockProvider = locks,
                    MaxAllowedUploadSizeInBytesLong = MedicalFileEndpoints.MaxFileBytes,
                    Expiration = new SlidingExpiration(TimeSpan.FromHours(24)),
                    AllowedExtensions = new TusExtensions(
                        TusExtensions.Creation,
                        TusExtensions.Checksum,
                        TusExtensions.Expiration,
                        TusExtensions.Termination),
                    MetadataParsingStrategy = MetadataParsingStrategy.Original,
                    ClientReadTimeout = TimeSpan.FromSeconds(60),
                    Events = new Events
                    {
                        OnBeforeCreateAsync = ValidateBeforeCreateAsync,
                        OnAuthorizeAsync = context => AuthorizeTusRequestAsync(context, store)
                    }
                });
            })
            .RequireAuthorization("medical_write")
            .RequireRateLimiting("medical_upload");

        endpoints.MapPost(
            "/api/v1/patients/{patientId:guid}/medical-file-uploads/{uploadId}/finalize",
            FinalizeAsync)
            .RequireAuthorization("medical_write")
            .RequireRateLimiting("medical_upload");

        return endpoints;
    }

    private static Task ValidateBeforeCreateAsync(BeforeCreateContext context)
    {
        if (!TryGetPrincipalContext(context.HttpContext.User, out var clinicId, out var actorId, out _))
        {
            context.FailRequest(HttpStatusCode.Unauthorized, "medical_upload_unauthorized");
            return Task.CompletedTask;
        }

        if (context.UploadLengthIsDeferred || context.UploadLength is < 1 or > MedicalFileEndpoints.MaxFileBytes)
        {
            context.FailRequest(HttpStatusCode.RequestEntityTooLarge, "medical_upload_size_invalid");
            return Task.CompletedTask;
        }

        if (!TryReadMetadata(context.Metadata, out var metadata) ||
            metadata.ClinicId != clinicId ||
            metadata.ActorId != actorId ||
            !AllowedMetadataKeys(context.Metadata))
        {
            context.FailRequest(HttpStatusCode.BadRequest, "medical_upload_metadata_invalid");
            return Task.CompletedTask;
        }

        var routePatient = context.HttpContext.Request.RouteValues["patientId"]?.ToString();
        if (!Guid.TryParse(routePatient, out var patientId) ||
            metadata.PatientId != patientId ||
            metadata.OperationId == Guid.Empty ||
            MedicalFileEndpoints.NormalizeFileName(metadata.FileName) is null ||
            !IsAllowedContentType(metadata.ContentType))
        {
            context.FailRequest(HttpStatusCode.BadRequest, "medical_upload_metadata_invalid");
        }

        return Task.CompletedTask;
    }

    private static async Task AuthorizeTusRequestAsync(AuthorizeContext context, TusDiskStore store)
    {
        var http = context.HttpContext;
        var environment = http.RequestServices.GetRequiredService<IWebHostEnvironment>();
        if (!IsSecureTransport(http, environment))
        {
            context.FailRequest(HttpStatusCode.BadRequest, "medical_files_requires_https");
            return;
        }

        var objectStore = http.RequestServices.GetRequiredService<IMedicalObjectStore>();
        if (!objectStore.IsConfigured)
        {
            context.FailRequest(HttpStatusCode.ServiceUnavailable, "medical_storage_unavailable");
            return;
        }

        if (!TryGetPrincipalContext(http.User, out var clinicId, out var actorId, out var role) ||
            !Guid.TryParse(http.Request.RouteValues["patientId"]?.ToString(), out var patientId))
        {
            context.FailRequest(HttpStatusCode.Unauthorized, "medical_upload_unauthorized");
            return;
        }

        try
        {
            var db = http.RequestServices.GetRequiredService<DentalDb>();
            var configuration = http.RequestServices.GetRequiredService<IConfiguration>();
            if (!await HasTenantAccessAsync(db, configuration, clinicId, actorId, role, patientId, context.CancellationToken))
            {
                context.FailRequest(HttpStatusCode.NotFound, "medical_upload_not_found");
                return;
            }

            if (!string.IsNullOrEmpty(context.FileId))
            {
                if (!Guid.TryParseExact(context.FileId, "N", out _))
                {
                    context.FailRequest(HttpStatusCode.NotFound, "medical_upload_not_found");
                    return;
                }

                if (!await store.FileExistAsync(context.FileId, context.CancellationToken))
                {
                    context.FailRequest(HttpStatusCode.NotFound, "medical_upload_not_found");
                    return;
                }

                var rawMetadata = await ((ITusCreationStore)store)
                    .GetUploadMetadataAsync(context.FileId, context.CancellationToken);
                if (string.IsNullOrWhiteSpace(rawMetadata) ||
                    !TryReadMetadata(rawMetadata, out var metadata) ||
                    !MetadataMatchesPrincipal(metadata, clinicId, patientId, actorId))
                {
                    context.FailRequest(HttpStatusCode.NotFound, "medical_upload_not_found");
                    return;
                }
            }

            http.Response.Headers.CacheControl = "no-store";
            http.Response.Headers.Pragma = "no-cache";
            http.Response.Headers["X-Content-Type-Options"] = "nosniff";
        }
        catch (OperationCanceledException) when (context.CancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception exception)
        {
            http.RequestServices.GetRequiredService<ILogger<MedicalTusUploadEndpoints>>()
                .LogError(exception, "Medical tus authorization failed closed.");
            context.FailRequest(HttpStatusCode.ServiceUnavailable, "medical_upload_authorization_unavailable");
        }
    }

    private static async Task<IResult> FinalizeAsync(
        Guid patientId,
        string uploadId,
        FinalizeMedicalTusUploadRequest input,
        ClaimsPrincipal user,
        DentalDb db,
        IMedicalObjectStore objectStore,
        IMedicalFileScanner scanner,
        HttpContext http,
        IWebHostEnvironment environment,
        IConfiguration configuration,
        ILogger<MedicalTusUploadEndpoints> logger,
        CancellationToken cancellationToken)
    {
        if (!IsSecureTransport(http, environment))
            return Results.BadRequest(new { error = "medical_files_requires_https" });

        http.Response.Headers.CacheControl = "no-store, no-cache, must-revalidate";
        http.Response.Headers.Pragma = "no-cache";

        if (!objectStore.IsConfigured)
            return Results.StatusCode(StatusCodes.Status503ServiceUnavailable);
        if (input.OperationId == Guid.Empty || !Guid.TryParseExact(uploadId, "N", out _))
            return Results.BadRequest(new { error = "invalid_medical_upload_reference" });
        if (!TryGetPrincipalContext(user, out var clinicId, out var actorId, out var role))
            return Results.Unauthorized();

        if (!await HasTenantAccessAsync(db, configuration, clinicId, actorId, role, patientId, cancellationToken))
            return Results.NotFound();

        var tusRoot = PrepareStagingRoot(configuration, environment);
        var tusStore = new TusDiskStore(Path.Combine(tusRoot, "uploads"));

        // The operation ID and tus ID together make finalization retry-safe even if
        // the HTTP response was lost after the database transaction committed.
        var existing = await FindExistingAsync(
            db, configuration, clinicId, role, patientId,
            uploadId, input.OperationId, cancellationToken);
        if (existing is not null)
            return ExistingResult(existing, uploadId, input.OperationId, actorId, patientId);

        if (!await tusStore.FileExistAsync(uploadId, cancellationToken))
        {
            // A concurrent finalizer may have committed the file and removed its
            // staging resource after our first idempotency lookup. Re-read the
            // durable record before reporting a false 404.
            existing = await FindExistingAsync(
                db, configuration, clinicId, role, patientId,
                uploadId, input.OperationId, cancellationToken);
            return existing is null
                ? Results.NotFound()
                : ExistingResult(existing, uploadId, input.OperationId, actorId, patientId);
        }

        long? length;
        long offset;
        try
        {
            length = await tusStore.GetUploadLengthAsync(uploadId, cancellationToken);
            if (!length.HasValue)
            {
                existing = await FindExistingAsync(
                    db, configuration, clinicId, role, patientId,
                    uploadId, input.OperationId, cancellationToken);
                return existing is null
                    ? Results.NotFound()
                    : ExistingResult(existing, uploadId, input.OperationId, actorId, patientId);
            }

            offset = await tusStore.GetUploadOffsetAsync(uploadId, cancellationToken);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception)
        {
            if (await tusStore.FileExistAsync(uploadId, CancellationToken.None))
                throw;

            existing = await FindExistingAsync(
                db, configuration, clinicId, role, patientId,
                uploadId, input.OperationId, CancellationToken.None);
            return existing is null
                ? Results.NotFound()
                : ExistingResult(existing, uploadId, input.OperationId, actorId, patientId);
        }

        if (length.Value is < 1 or > MedicalFileEndpoints.MaxFileBytes)
            return Results.BadRequest(new { error = "medical_upload_length_invalid" });
        if (offset != length.Value)
            return Results.Conflict(new { error = "medical_upload_incomplete", uploadOffset = offset, uploadLength = length.Value });

        var tusFile = await tusStore.GetFileAsync(uploadId, cancellationToken);
        if (tusFile is null)
        {
            existing = await FindExistingAsync(
                db, configuration, clinicId, role, patientId,
                uploadId, input.OperationId, cancellationToken);
            return existing is null
                ? Results.NotFound()
                : ExistingResult(existing, uploadId, input.OperationId, actorId, patientId);
        }

        var metadataValues = await tusFile.GetMetadataAsync(cancellationToken);
        if (!TryReadMetadata(metadataValues, out var metadata) ||
            !MetadataMatchesPrincipal(metadata, clinicId, patientId, actorId) ||
            metadata.OperationId != input.OperationId)
            return Results.NotFound();

        var fileName = MedicalFileEndpoints.NormalizeFileName(metadata.FileName);
        if (fileName is null || !IsAllowedContentType(metadata.ContentType))
        {
            await DeleteTusFileBestEffortAsync(tusStore, uploadId, logger);
            return Results.BadRequest(new { error = "medical_upload_metadata_invalid" });
        }

        await using var stream = await tusFile.GetContentAsync(cancellationToken);
        if (!stream.CanSeek || stream.Length != length.Value)
        {
            await stream.DisposeAsync();
            await DeleteTusFileBestEffortAsync(tusStore, uploadId, logger);
            return Results.BadRequest(new { error = "medical_upload_content_length_mismatch" });
        }

        var prefix = new byte[(int)Math.Min(132L, length.Value)];
        try
        {
            stream.Position = 0;
            await stream.ReadExactlyAsync(prefix, cancellationToken);
            if (!MedicalFileEndpoints.TryDetectContentType(prefix, out var detectedType))
            {
                await stream.DisposeAsync();
                await DeleteTusFileBestEffortAsync(tusStore, uploadId, logger);
                return Results.StatusCode(StatusCodes.Status415UnsupportedMediaType);
            }
            if (!MedicalFileEndpoints.IsCompatibleFileName(fileName, detectedType))
            {
                await stream.DisposeAsync();
                await DeleteTusFileBestEffortAsync(tusStore, uploadId, logger);
                return Results.StatusCode(StatusCodes.Status415UnsupportedMediaType);
            }

            var suppliedType = metadata.ContentType.Trim().ToLowerInvariant();
            var dicomOctetStream = detectedType == "application/dicom" &&
                                   suppliedType == "application/octet-stream";
            if (suppliedType != detectedType && !dicomOctetStream)
            {
                await stream.DisposeAsync();
                await DeleteTusFileBestEffortAsync(tusStore, uploadId, logger);
                return Results.StatusCode(StatusCodes.Status415UnsupportedMediaType);
            }

            stream.Position = 0;
            var hashBytes = await SHA256.HashDataAsync(stream, cancellationToken);
            var expectedHash = Convert.FromHexString(metadata.Sha256Hex);
            var hashMatches = CryptographicOperations.FixedTimeEquals(hashBytes, expectedHash);
            var sha256 = Convert.ToHexString(hashBytes);
            CryptographicOperations.ZeroMemory(hashBytes);
            CryptographicOperations.ZeroMemory(expectedHash);
            if (!hashMatches)
            {
                await stream.DisposeAsync();
                await DeleteTusFileBestEffortAsync(tusStore, uploadId, logger);
                return Results.UnprocessableEntity(new { error = "medical_upload_sha256_mismatch" });
            }

            // The incomplete tus payload remains in the private encrypted staging
            // volume. It is not copied to SeaweedFS until ClamAV returns a clean verdict.
            bool clean;
            try
            {
                stream.Position = 0;
                clean = await scanner.IsCleanAsync(stream, cancellationToken);
            }
            catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
            {
                throw;
            }
            catch (Exception exception)
            {
                logger.LogError(exception, "ClamAV is unavailable while finalizing tus upload {TusUploadId}; staging file retained for retry.", uploadId);
                return Results.StatusCode(StatusCodes.Status503ServiceUnavailable);
            }

            if (!clean)
            {
                await stream.DisposeAsync();
                await DeleteTusFileBestEffortAsync(tusStore, uploadId, logger);
                return Results.UnprocessableEntity(new { error = "medical_file_rejected_by_antivirus" });
            }

            stream.Position = 0;

            var file = new MedicalFile
            {
                Id = Guid.NewGuid(),
                ClinicId = clinicId,
                PatientId = patientId,
                UploadedById = actorId,
                OperationId = input.OperationId,
                TusUploadId = uploadId,
                ObjectKey = "medical-files/" + Guid.NewGuid().ToString("N"),
                OriginalFileName = fileName,
                ContentType = detectedType,
                Sha256Hex = sha256,
                ByteLength = length.Value,
                CreatedAt = DateTimeOffset.UtcNow
            };

            try
            {
                stream.Position = 0;
                await objectStore.PutStreamAsync(
                    file.ObjectKey, stream, file.ByteLength, file.ContentType, cancellationToken);
            }
            catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
            {
                await DeleteObjectBestEffortAsync(objectStore, file.ObjectKey, logger);
                throw;
            }
            catch (Exception exception)
            {
                logger.LogError(exception, "SeaweedFS rejected or failed the resumable medical object write for {MedicalFileId}.", file.Id);
                await DeleteObjectBestEffortAsync(objectStore, file.ObjectKey, logger);
                return Results.StatusCode(StatusCodes.Status503ServiceUnavailable);
            }

            var commitAttempted = false;
            try
            {
                await using var transaction = await db.Database.BeginTransactionAsync(cancellationToken);
                await SetTenantContextAsync(db, configuration, clinicId, role, cancellationToken);

                var staffActive = await db.Staff.AsNoTracking().AnyAsync(x =>
                    x.Id == actorId &&
                    x.TenantId == clinicId.ToString("D") &&
                    x.Active &&
                    x.Role == role, cancellationToken);
                var clinicActive = await db.Clinics.AsNoTracking()
                    .AnyAsync(x => x.Id == clinicId && x.Status == ClinicStatuses.Active, cancellationToken);
                var patientExists = await db.Patients.AsNoTracking().AnyAsync(x =>
                    x.Id == patientId && x.TenantId == clinicId.ToString("D"), cancellationToken);
                if (!staffActive || !clinicActive || !patientExists)
                {
                    await transaction.CommitAsync(cancellationToken);
                    await DeleteObjectBestEffortAsync(objectStore, file.ObjectKey, logger);
                    return Results.NotFound();
                }

                var concurrent = await db.MedicalFiles.AsNoTracking().FirstOrDefaultAsync(x =>
                    x.TenantId == clinicId.ToString("D") &&
                    (x.TusUploadId == uploadId || x.OperationId == input.OperationId),
                    cancellationToken);
                if (concurrent is not null)
                {
                    await transaction.CommitAsync(cancellationToken);
                    await DeleteObjectBestEffortAsync(objectStore, file.ObjectKey, logger);
                    await stream.DisposeAsync();
                    await DeleteTusFileBestEffortAsync(tusStore, uploadId, logger);
                    return ExistingResult(concurrent, uploadId, input.OperationId, actorId, patientId);
                }

                db.MedicalFiles.Add(file);
                Security.Audit(db, user, "medical_file.created", "medical_file", file.Id);
                await db.SaveChangesAsync(cancellationToken);
                commitAttempted = true;
                await transaction.CommitAsync(cancellationToken);
            }
            catch (DbUpdateException exception)
            {
                logger.LogWarning(exception, "Medical tus finalization collided with an existing idempotency key.");
                await DeleteObjectBestEffortAsync(objectStore, file.ObjectKey, logger);

                // Resolve the race after the losing transaction has rolled back.
                // A replay of the same upload/operation must converge on the winner
                // instead of returning a permanent conflict to a retrying client.
                var concurrent = await FindExistingAsync(
                    db, configuration, clinicId, role, patientId,
                    uploadId, input.OperationId, CancellationToken.None);
                if (concurrent is not null)
                {
                    await stream.DisposeAsync();
                    await DeleteTusFileBestEffortAsync(tusStore, uploadId, logger);
                    return ExistingResult(
                        concurrent, uploadId, input.OperationId, actorId, patientId);
                }

                return Results.Conflict(new { error = "medical_file_metadata_conflict" });
            }
            catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
            {
                if (!commitAttempted)
                    await DeleteObjectBestEffortAsync(objectStore, file.ObjectKey, logger);
                throw;
            }
            catch (Exception exception)
            {
                if (!commitAttempted)
                    await DeleteObjectBestEffortAsync(objectStore, file.ObjectKey, logger);
                else
                    logger.LogError(exception, "Medical tus commit outcome is uncertain; object {ObjectKey} retained for reconciliation.", file.ObjectKey);
                logger.LogError(exception, "Medical tus metadata finalization failed for {MedicalFileId}.", file.Id);
                return Results.StatusCode(StatusCodes.Status503ServiceUnavailable);
            }

            await stream.DisposeAsync();
            await DeleteTusFileBestEffortAsync(tusStore, uploadId, logger);
            return Results.Created(
                "/api/v1/patients/" + patientId + "/medical-files/" + file.Id,
                new
                {
                    file.Id, file.OriginalFileName, file.ContentType,
                    file.ByteLength, file.Sha256Hex, repeated = false
                });
        }
        finally
        {
            CryptographicOperations.ZeroMemory(prefix);
        }
    }

    private static async Task<MedicalFile?> FindExistingAsync(
        DentalDb db,
        IConfiguration configuration,
        Guid clinicId,
        string role,
        Guid patientId,
        string uploadId,
        Guid operationId,
        CancellationToken cancellationToken)
    {
        await using var transaction = await db.Database.BeginTransactionAsync(cancellationToken);
        await SetTenantContextAsync(db, configuration, clinicId, role, cancellationToken);
        var existing = await db.MedicalFiles.AsNoTracking().FirstOrDefaultAsync(x =>
            x.TenantId == clinicId.ToString("D") &&
            (x.TusUploadId == uploadId || x.OperationId == operationId),
            cancellationToken);
        await transaction.CommitAsync(cancellationToken);
        return existing;
    }

    private static IResult ExistingResult(
        MedicalFile existing, string uploadId, Guid operationId, Guid actorId, Guid patientId)
    {
        if (existing.PatientId != patientId ||
            existing.UploadedById != actorId ||
            existing.OperationId != operationId ||
            existing.TusUploadId != uploadId)
            return Results.Conflict(new { error = "operation_payload_mismatch" });

        return Results.Ok(new
        {
            existing.Id,
            existing.OriginalFileName,
            existing.ContentType,
            existing.ByteLength,
            existing.Sha256Hex,
            repeated = true
        });
    }

    private static async Task<bool> HasTenantAccessAsync(
        DentalDb db,
        IConfiguration configuration,
        Guid clinicId,
        Guid actorId,
        string role,
        Guid patientId,
        CancellationToken cancellationToken)
    {
        await using var transaction = await db.Database.BeginTransactionAsync(cancellationToken);
        await SetTenantContextAsync(db, configuration, clinicId, role, cancellationToken);
        var staffActive = await db.Staff.AsNoTracking().AnyAsync(x =>
            x.Id == actorId &&
            x.TenantId == clinicId.ToString("D") &&
            x.Active &&
            x.Role == role, cancellationToken);
        var clinicActive = await db.Clinics.AsNoTracking()
            .AnyAsync(x => x.Id == clinicId && x.Status == ClinicStatuses.Active, cancellationToken);
        var patientExists = await db.Patients.AsNoTracking().AnyAsync(x =>
            x.Id == patientId && x.TenantId == clinicId.ToString("D"), cancellationToken);
        await transaction.CommitAsync(cancellationToken);
        return staffActive && clinicActive && patientExists;
    }

    private static async Task SetTenantContextAsync(
        DentalDb db,
        IConfiguration configuration,
        Guid clinicId,
        string role,
        CancellationToken cancellationToken)
    {
        await db.Database.ExecuteSqlInterpolatedAsync(
            $"SELECT set_config('app.clinic_id', {clinicId.ToString("D")}, true)",
            cancellationToken);
        await db.Database.ExecuteSqlInterpolatedAsync(
            $"SELECT set_config('app.actor_role', {role}, true)",
            cancellationToken);
        var signature = RlsTenantContext.CreateSignature(clinicId, role, configuration);
        await db.Database.ExecuteSqlInterpolatedAsync(
            $"SELECT set_config('app.clinic_signature', {signature}, true)",
            cancellationToken);
    }

    private static bool TryGetPrincipalContext(
        ClaimsPrincipal user, out Guid clinicId, out Guid actorId, out string role)
    {
        clinicId = Guid.Empty;
        actorId = Guid.Empty;
        role = user.FindFirst(ClaimTypes.Role)?.Value ?? "";
        return Guid.TryParse(user.FindFirst("clinic_id")?.Value, out clinicId) &&
               Guid.TryParse(user.FindFirst("sub")?.Value, out actorId) &&
               clinicId != Guid.Empty &&
               actorId != Guid.Empty &&
               role is Roles.Owner or Roles.Dentist;
    }

    private static bool MetadataMatchesPrincipal(
        UploadMetadata metadata, Guid clinicId, Guid patientId, Guid actorId) =>
        metadata.ClinicId == clinicId &&
        metadata.PatientId == patientId &&
        metadata.ActorId == actorId;

    private static bool AllowedMetadataKeys(Dictionary<string, Metadata> values) =>
        values.Count == RequiredMetadataKeys.Length &&
        RequiredMetadataKeys.All(values.ContainsKey);

    private static bool TryReadMetadata(
        Dictionary<string, Metadata> values, out UploadMetadata metadata)
    {
        metadata = null!;
        if (values is null || !AllowedMetadataKeys(values))
            return false;

        var clinic = Value(values, "clinicId");
        var patient = Value(values, "patientId");
        var actor = Value(values, "actorId");
        var operation = Value(values, "operationId");
        var fileName = Value(values, "filename");
        var contentType = Value(values, "contentType");
        var sha256 = Value(values, "sha256");
        if (!Guid.TryParse(clinic, out var clinicId) ||
            !Guid.TryParse(patient, out var patientId) ||
            !Guid.TryParse(actor, out var actorId) ||
            !Guid.TryParse(operation, out var operationId) ||
            operationId == Guid.Empty ||
            string.IsNullOrWhiteSpace(fileName) ||
            string.IsNullOrWhiteSpace(contentType) ||
            fileName.Length > 512 ||
            contentType.Length > 80 ||
            fileName.Any(char.IsControl) ||
            contentType.Any(char.IsControl) ||
            !IsValidSha256(sha256))
            return false;

        metadata = new UploadMetadata(
            clinicId, patientId, actorId, operationId, fileName, contentType, sha256);
        return true;
    }

    private static bool TryReadMetadata(string raw, out UploadMetadata metadata)
    {
        try
        {
            return TryReadMetadata(Metadata.Parse(raw), out metadata);
        }
        catch (FormatException)
        {
            metadata = null!;
            return false;
        }
        catch (ArgumentException)
        {
            metadata = null!;
            return false;
        }
    }

    private static string Value(Dictionary<string, Metadata> values, string key) =>
        values.TryGetValue(key, out var item) ? item.GetString(Encoding.UTF8) : "";

    private static bool IsAllowedContentType(string value) =>
        value.Trim().ToLowerInvariant() is
            "image/png" or "image/jpeg" or "application/pdf" or
            "application/dicom" or "application/octet-stream";

    private static bool IsValidSha256(string value) =>
        value.Length == 64 && value.All(character => Uri.IsHexDigit(character));

    private static bool TryGetTusOptions(
        IConfiguration configuration, out MedicalObjectStorageOptions options)
    {
        options = configuration.GetSection("MedicalStorage").Get<MedicalObjectStorageOptions>()
            ?? new MedicalObjectStorageOptions();
        return options.Enabled && !string.IsNullOrWhiteSpace(options.TusStagingPath);
    }

    private static string PrepareStagingRoot(IConfiguration configuration, IWebHostEnvironment environment)
    {
        if (!TryGetTusOptions(configuration, out var options))
            throw new InvalidOperationException("Private medical storage and TusStagingPath must be configured before enabling resumable uploads.");
        if (!environment.IsDevelopment() && !options.TusStagingVolumeEncrypted)
            throw new InvalidOperationException("Production tus staging must use an encrypted persistent volume.");

        var fullPath = Path.GetFullPath(options.TusStagingPath);
        if (Path.GetPathRoot(fullPath) == fullPath)
            throw new InvalidOperationException("Tus staging cannot use a filesystem root directory.");

        var webRoot = Path.GetFullPath(environment.WebRootPath ?? Path.Combine(environment.ContentRootPath, "wwwroot"));
        var relative = Path.GetRelativePath(webRoot, fullPath);
        if (relative == "." ||
            (!relative.StartsWith(".." + Path.DirectorySeparatorChar, StringComparison.Ordinal) &&
             relative != ".." && !Path.IsPathRooted(relative)))
            throw new InvalidOperationException("Tus staging must be outside the public web root.");

        var uploads = Path.Combine(fullPath, "uploads");
        var locks = Path.Combine(fullPath, "locks");
        Directory.CreateDirectory(uploads);
        Directory.CreateDirectory(locks);

        if (OperatingSystem.IsLinux() || OperatingSystem.IsMacOS())
        {
            var privateDirectory = UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute;
            File.SetUnixFileMode(fullPath, privateDirectory);
            File.SetUnixFileMode(uploads, privateDirectory);
            File.SetUnixFileMode(locks, privateDirectory);
        }

        return fullPath;
    }

    private static bool IsSecureTransport(HttpContext context, IWebHostEnvironment environment)
    {
        if (context.Request.IsHttps) return true;
        if (!environment.IsDevelopment()) return false;
        var host = context.Request.Host.Host;
        var localHost = host.Equals("localhost", StringComparison.OrdinalIgnoreCase) ||
                        host.Equals("127.0.0.1", StringComparison.Ordinal) ||
                        host.Equals("::1", StringComparison.Ordinal);
        var remoteAddress = context.Connection.RemoteIpAddress;
        return localHost && remoteAddress is not null && IPAddress.IsLoopback(remoteAddress);
    }

    private static async Task DeleteTusFileBestEffortAsync(
        TusDiskStore store, string uploadId, ILogger logger)
    {
        try
        {
            if (await store.FileExistAsync(uploadId, CancellationToken.None))
                await store.DeleteFileAsync(uploadId, CancellationToken.None);
        }
        catch (Exception exception)
        {
            logger.LogWarning(exception, "Unable to remove finalized/rejected tus staging file {TusUploadId}.", uploadId);
        }
    }

    private static async Task DeleteObjectBestEffortAsync(
        IMedicalObjectStore store, string objectKey, ILogger logger)
    {
        try { await store.DeleteAsync(objectKey, CancellationToken.None); }
        catch (Exception exception)
        {
            logger.LogError(exception, "Medical object compensation failed for {ObjectKey}; orphan reconciliation is required.", objectKey);
        }
    }
}

public sealed class MedicalTusStagingCleanupService(
    IConfiguration configuration,
    IWebHostEnvironment environment,
    ILogger<MedicalTusStagingCleanupService> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        var options = configuration.GetSection("MedicalStorage").Get<MedicalObjectStorageOptions>()
            ?? new MedicalObjectStorageOptions();
        if (!options.Enabled || string.IsNullOrWhiteSpace(options.TusStagingPath))
            return;
        if (!environment.IsDevelopment() && !options.TusStagingVolumeEncrypted)
        {
            logger.LogCritical("Medical tus cleanup refused to run because the production staging volume is not attested as encrypted.");
            return;
        }

        var root = Path.GetFullPath(options.TusStagingPath);
        var uploads = Path.Combine(root, "uploads");
        Directory.CreateDirectory(uploads);
        var store = new TusDiskStore(uploads);
        using var timer = new PeriodicTimer(TimeSpan.FromHours(1));

        while (await timer.WaitForNextTickAsync(stoppingToken))
        {
            try
            {
                var removed = await store.RemoveExpiredFilesAsync(stoppingToken);
                if (removed > 0)
                    logger.LogInformation("Removed {ExpiredTusUploads} expired incomplete medical uploads.", removed);
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
            {
                break;
            }
            catch (Exception exception)
            {
                logger.LogError(exception, "Medical tus staging cleanup failed.");
            }
        }
    }
}
