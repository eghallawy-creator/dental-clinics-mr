using System.Security.Claims;
using System.Security.Cryptography;
using Microsoft.AspNetCore.Http.Features;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using Dental.Api.Storage;

namespace Dental.Api;

public static class ClinicalFileEndpoints
{
    private static readonly HashSet<string> AllowedMediaTypes = new(StringComparer.OrdinalIgnoreCase)
    {
        "application/pdf", "image/jpeg", "image/png", "application/dicom"
    };

    public static IEndpointRouteBuilder MapClinicalFileEndpoints(this IEndpointRouteBuilder routes)
    {
        const string collection = "/api/v1/patients/{patientId:guid}/files";

        // Raw-body upload: Content-Length is mandatory in this first slice.
        // The request is streamed to a temporary file; it is never buffered in RAM.
        routes.MapPost(collection, async (
            Guid patientId,
            HttpContext context,
            ClaimsPrincipal user,
            DentalDb db,
            IClinicObjectStore store,
            IClinicalFileScanner scanner,
            IEnvelopeEncryptionService envelopeEncryption,
            IOptions<SeaweedS3Options> storageOptions,
            IOptions<ClamAvOptions> clamAvOptions,
            IOptions<KmsEnvelopeOptions> kmsOptions,
            CancellationToken cancellationToken) =>
        {
            var clinicId = Security.Clinic(user);
            var clinicKey = clinicId.ToString("D");

            if (!await db.Patients.AsNoTracking().AnyAsync(
                p => p.TenantId == clinicKey && p.Id == patientId, cancellationToken))
                return Results.NotFound();

            if (!Guid.TryParse(context.Request.Headers["Idempotency-Key"], out var operationId) ||
                operationId == Guid.Empty)
                return Results.BadRequest(new { error = "idempotency_key_must_be_uuid" });

            var contentLength = context.Request.ContentLength;
            if (contentLength is null)
                return Results.StatusCode(StatusCodes.Status411LengthRequired);

            var maxBytes = storageOptions.Value.MaxObjectBytes;
            if (contentLength <= 0 || contentLength > maxBytes ||
                contentLength > clamAvOptions.Value.MaxScanBytes ||
                contentLength > kmsOptions.Value.MaxPlaintextBytes)
                return Results.StatusCode(StatusCodes.Status413PayloadTooLarge);

            var mediaType = context.Request.ContentType?.Split(';', 2)[0].Trim();
            if (string.IsNullOrWhiteSpace(mediaType) || !AllowedMediaTypes.Contains(mediaType))
                return Results.StatusCode(StatusCodes.Status415UnsupportedMediaType);

            var bodyLimit = context.Features.Get<IHttpMaxRequestBodySizeFeature>();
            if (bodyLimit is { IsReadOnly: false })
                bodyLimit.MaxRequestBodySize = maxBytes;

            var tempPath = Path.Combine(Path.GetTempPath(), $"dental-upload-{Guid.NewGuid():N}.tmp");
            var encryptedTempPath = Path.Combine(Path.GetTempPath(), $"dental-encrypted-{Guid.NewGuid():N}.tmp");
            try
            {
                string sha256;
                long copied = 0;
                using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
                await using (var output = new FileStream(tempPath, FileMode.CreateNew, FileAccess.Write,
                    FileShare.None, 128 * 1024, FileOptions.Asynchronous | FileOptions.SequentialScan))
                {
                    if (!OperatingSystem.IsWindows())
                        File.SetUnixFileMode(tempPath, UnixFileMode.UserRead | UnixFileMode.UserWrite);
                    var buffer = new byte[128 * 1024];
                    while (true)
                    {
                        var read = await context.Request.Body.ReadAsync(buffer.AsMemory(), cancellationToken);
                        if (read == 0) break;
                        copied += read;
                        if (copied > maxBytes || copied > contentLength)
                            return Results.StatusCode(StatusCodes.Status413PayloadTooLarge);
                        hash.AppendData(buffer, 0, read);
                        await output.WriteAsync(buffer.AsMemory(0, read), cancellationToken);
                    }
                    await output.FlushAsync(cancellationToken);
                    sha256 = Convert.ToHexString(hash.GetHashAndReset());
                }

                if (copied != contentLength)
                    return Results.BadRequest(new { error = "content_length_mismatch" });

                // Do not trust a caller-supplied Content-Type. Validate the file signature
                // before creating metadata or writing bytes to object storage.
                var signature = new byte[132];
                var signatureLength = 0;
                await using (var signatureStream = new FileStream(tempPath, FileMode.Open, FileAccess.Read,
                    FileShare.Read, 256, FileOptions.Asynchronous | FileOptions.SequentialScan))
                {
                    while (signatureLength < signature.Length)
                    {
                        var read = await signatureStream.ReadAsync(
                            signature.AsMemory(signatureLength), cancellationToken);
                        if (read == 0) break;
                        signatureLength += read;
                    }
                }

                if (!ClinicalMediaTypeSniffer.Matches(signature.AsSpan(0, signatureLength), mediaType))
                    return Results.StatusCode(StatusCodes.Status415UnsupportedMediaType);

                var existing = await db.ClinicalFiles.FirstOrDefaultAsync(
                    f => f.TenantId == clinicKey && f.OperationId == operationId, cancellationToken);
                ClinicalFile file;
                if (existing is not null)
                {
                    if (existing.PatientId != patientId || existing.ByteLength != copied ||
                        existing.MediaType != mediaType || existing.Sha256Hex != sha256)
                        return Results.Conflict(new { error = "operation_payload_mismatch" });

                    if (existing.State == "rejected")
                        return Results.UnprocessableEntity(new
                        {
                            error = "malware_detected", existing.Id, existing.State, repeated = true
                        });

                    if (existing.State == "available")
                    {
                        return Results.Accepted($"/api/v1/patients/{patientId:D}/files", new
                        {
                            existing.Id, existing.State, existing.ByteLength, existing.Sha256Hex,
                            repeated = true
                        });
                    }

                    if (existing.State != "failed")
                        return Results.Conflict(new { error = "upload_reconciliation_required", existing.Id, existing.State });

                    // A failed attempt can be retried with the same idempotency key
                    // and identical bytes; the deterministic object key remains stable.
                    existing.State = "uploading";
                    existing.VerifiedAt = null;
                    existing.CiphertextByteLength = 0;
                    existing.CiphertextSha256Hex = "";
                    existing.EncryptionKeyId = "";
                    existing.EncryptedDataKeyBase64 = "";
                    existing.EncryptionAlgorithm = "";
                    existing.Version++;
                    file = existing;
                    Security.Audit(db, user, "clinical_file.upload_retried", "clinical_file", file.Id);
                }
                else
                {
                    file = new ClinicalFile
                    {
                        ClinicId = clinicId,
                        PatientId = patientId,
                        AuthorId = Security.Actor(user),
                        OperationId = operationId,
                        MediaType = mediaType,
                        ByteLength = copied,
                        Sha256Hex = sha256,
                        State = "uploading"
                    };
                    db.ClinicalFiles.Add(file);
                    Security.Audit(db, user, "clinical_file.upload_started", "clinical_file", file.Id);
                }

                try
                {
                    await db.SaveChangesAsync(cancellationToken);
                }
                catch (DbUpdateException ex) when (BookingConcurrency.IsRetryable(ex))
                {
                    return Results.Conflict(new { error = "concurrent_upload_retry" });
                }

                try
                {
                    // Malware scanning is performed on the original plaintext bytes.
                    await using var scanInput = new FileStream(tempPath, FileMode.Open, FileAccess.Read,
                        FileShare.Read, 128 * 1024, FileOptions.Asynchronous | FileOptions.SequentialScan);
                    var verdict = await scanner.ScanAsync(scanInput, cancellationToken);
                    if (verdict == ClinicalFileScanResult.Infected)
                    {
                        file.State = "rejected";
                        file.Version++;
                        Security.Audit(db, user, "clinical_file.malware_rejected", "clinical_file", file.Id);
                        await db.SaveChangesAsync(cancellationToken);
                        return Results.UnprocessableEntity(new { error = "malware_detected", file.Id, file.State });
                    }

                    // Encrypt the clean plaintext with a per-file AES-256-GCM data key
                    // wrapped by KMS. Only ciphertext is sent to SeaweedFS.
                    var encryption = await envelopeEncryption.EncryptFileAsync(
                        tempPath, encryptedTempPath, clinicId, file.Id, sha256, cancellationToken);
                    await using var encryptedInput = new FileStream(encryptedTempPath, FileMode.Open, FileAccess.Read,
                        FileShare.Read, 128 * 1024, FileOptions.Asynchronous | FileOptions.SequentialScan);
                    await store.PutAsync(clinicId, file.Id, encryptedInput,
                        encryption.CiphertextLength, "application/octet-stream",
                        encryption.CiphertextSha256, cancellationToken);

                    await store.PromoteAsync(clinicId, file.Id, cancellationToken);
                    var objectVerified = await store.VerifyAsync(
                        clinicId, file.Id, encryption.CiphertextLength,
                        encryption.CiphertextSha256, cancellationToken);
                    if (!objectVerified)
                        throw new IOException("Stored encrypted clinical object failed post-promotion length/SHA-256 verification.");

                    file.CiphertextByteLength = encryption.CiphertextLength;
                    file.CiphertextSha256Hex = encryption.CiphertextSha256;
                    file.EncryptionKeyId = encryption.KeyId;
                    file.EncryptedDataKeyBase64 = encryption.EncryptedDataKeyBase64;
                    file.EncryptionAlgorithm = encryption.Algorithm;

                    file.State = "available";
                    file.VerifiedAt = DateTimeOffset.UtcNow;
                    file.Version++;
                    Security.Audit(db, user, "clinical_file.scan_clean_and_promoted", "clinical_file", file.Id);
                    await db.SaveChangesAsync(cancellationToken);

                    return Results.Accepted($"/api/v1/patients/{patientId:D}/files", new
                    {
                        file.Id, file.State, file.ByteLength, file.Sha256Hex, file.VerifiedAt,
                        message = "Upload passed ClamAV and was promoted from quarantine.",
                        repeated = false
                    });
                }
                catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
                {
                    try
                    {
                        file.State = "failed";
                        file.Version++;
                        Security.Audit(db, user, "clinical_file.upload_cancelled", "clinical_file", file.Id);
                        await db.SaveChangesAsync(CancellationToken.None);
                    }
                    catch { /* a reconciler handles metadata/object states after cancellation */ }
                    try { await store.DeleteAsync(clinicId, file.Id, CancellationToken.None); }
                    catch { /* orphan cleanup is retried by the storage reconciler */ }
                    throw;
                }
                catch
                {
                    try
                    {
                        file.State = "failed";
                        file.Version++;
                        Security.Audit(db, user, "clinical_file.upload_failed", "clinical_file", file.Id);
                        await db.SaveChangesAsync(CancellationToken.None);
                    }
                    catch { /* a reconciler handles metadata/object states after storage errors */ }
                    try { await store.DeleteAsync(clinicId, file.Id, CancellationToken.None); }
                    catch { /* orphan cleanup is retried by the storage reconciler */ }
                    return Results.Problem(
                        title: "Object storage upload failed",
                        statusCode: StatusCodes.Status503ServiceUnavailable);
                }
            }
            finally
            {
                try { if (File.Exists(tempPath)) File.Delete(tempPath); }
                catch { /* temporary-file sweeper handles locked leftovers */ }
                try { if (File.Exists(encryptedTempPath)) File.Delete(encryptedTempPath); }
                catch { /* temporary-file sweeper handles locked leftovers */ }
            }
        }).RequireAuthorization("medical_write");

        // Metadata listing only. Quarantined bytes are never exposed by this route.
        routes.MapGet(collection, async (
            Guid patientId, ClaimsPrincipal user, DentalDb db, CancellationToken cancellationToken) =>
        {
            var clinicKey = Security.Clinic(user).ToString("D");
            if (!await db.Patients.AsNoTracking().AnyAsync(
                p => p.TenantId == clinicKey && p.Id == patientId, cancellationToken))
                return Results.NotFound();

            var files = await db.ClinicalFiles.AsNoTracking()
                .Where(f => f.TenantId == clinicKey && f.PatientId == patientId)
                .OrderByDescending(f => f.CreatedAt)
                .Take(100)
                .Select(f => new
                {
                    f.Id, f.MediaType, f.ByteLength, f.Sha256Hex, f.State, f.CreatedAt
                })
                .ToListAsync(cancellationToken);
            Security.Audit(db, user, "clinical_files.list", "patient", patientId);
            await db.SaveChangesAsync(cancellationToken);
            return Results.Ok(files);
        }).RequireAuthorization("medical");

        return routes;
    }
}
