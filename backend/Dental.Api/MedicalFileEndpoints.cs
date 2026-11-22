using System.Security.Claims;
using System.Net;
using System.Security.Cryptography;
using Microsoft.EntityFrameworkCore;
using Microsoft.AspNetCore.Http.Features;

namespace Dental.Api;

public static class MedicalFileEndpoints
{
    public const int MaxFileBytes = 64 * 1024 * 1024;
    // Each transfer buffers at most 64 MiB; two shared slots cap aggregate in-memory pressure.
    private static readonly SemaphoreSlim TransferSlots = new(2, 2);

    private sealed class SensitiveFileBufferLease(byte[] content) : IDisposable
    {
        private int _disposed;
        public byte[] Content { get; } = content;

        public void Dispose()
        {
            if (Interlocked.Exchange(ref _disposed, 1) != 0) return;
            CryptographicOperations.ZeroMemory(Content);
            TransferSlots.Release();
        }
    }

    private sealed class ZeroingFileResult(
        SensitiveFileBufferLease lease, string contentType, string fileName) : IResult
    {
        public async Task ExecuteAsync(HttpContext context)
        {
            try
            {
                await Results.File(lease.Content, contentType, fileName).ExecuteAsync(context);
            }
            finally
            {
                lease.Dispose();
            }
        }
    }

    public static bool TryDetectContentType(ReadOnlySpan<byte> bytes, out string contentType)
    {
        contentType = "";
        ReadOnlySpan<byte> png = [137, 80, 78, 71, 13, 10, 26, 10];
        if (bytes.Length >= png.Length && bytes[..png.Length].SequenceEqual(png))
        {
            contentType = "image/png";
            return true;
        }
        if (bytes.Length >= 3 && bytes[0] == 0xff && bytes[1] == 0xd8 && bytes[2] == 0xff)
        {
            contentType = "image/jpeg";
            return true;
        }
        if (bytes.Length >= 5 && bytes[..5].SequenceEqual("%PDF-"u8))
        {
            contentType = "application/pdf";
            return true;
        }
        if (bytes.Length >= 132 && bytes.Slice(128, 4).SequenceEqual("DICM"u8))
        {
            contentType = "application/dicom";
            return true;
        }
        return false;
    }

    public static bool IsCompatibleFileName(string fileName, string contentType)
    {
        var extension = Path.GetExtension(fileName).ToLowerInvariant();
        return contentType switch
        {
            "image/png" => extension == ".png",
            "image/jpeg" => extension is ".jpg" or ".jpeg",
            "application/pdf" => extension == ".pdf",
            "application/dicom" => extension is ".dcm" or ".dicom",
            _ => false
        };
    }

    public static string? NormalizeFileName(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw) || raw.Length > 512)
            return null;
        var normalized = raw.Replace('\\', '/');
        var name = normalized[(normalized.LastIndexOf('/') + 1)..].Trim();
        name = new string(name.Where(c => !char.IsControl(c) && c != '/' && c != '\\').ToArray());
        if (name.Length is < 1 or > 180 || name is "." or "..")
            return null;
        return name;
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

    public static IEndpointRouteBuilder MapMedicalFiles(this IEndpointRouteBuilder api)
    {
        api.MapGet("/patients/{patientId:guid}/medical-files", async (
            Guid patientId, ClaimsPrincipal user, DentalDb db, IMedicalObjectStore store,
            HttpContext context, IWebHostEnvironment environment,
            CancellationToken cancellationToken) =>
        {
            if (!IsSecureTransport(context, environment))
                return Results.BadRequest(new { error = "medical_files_requires_https" });

            context.Response.Headers.CacheControl = "no-store, no-cache, must-revalidate";
            context.Response.Headers.Pragma = "no-cache";

            if (!store.IsConfigured)
                return Results.StatusCode(StatusCodes.Status503ServiceUnavailable);

            var clinic = Security.Clinic(user);
            if (!await db.Patients.AnyAsync(
                p => p.TenantId == clinic.ToString("D") && p.Id == patientId, cancellationToken))
                return Results.NotFound();

            var items = await db.MedicalFiles.AsNoTracking()
                .Where(f => f.TenantId == clinic.ToString("D") && f.PatientId == patientId)
                .OrderByDescending(f => f.CreatedAt)
                .Take(100)
                .Select(f => new
                {
                    f.Id, f.PatientId, f.OriginalFileName, f.ContentType,
                    f.ByteLength, f.Sha256Hex, f.CreatedAt
                })
                .ToListAsync(cancellationToken);

            Security.Audit(db, user, "medical_files.list", "patient", patientId);
            await db.SaveChangesAsync(cancellationToken);
            return Results.Ok(items);
        }).RequireAuthorization("medical");

        api.MapPost("/patients/{patientId:guid}/medical-files", async (
            Guid patientId, ClaimsPrincipal user, DentalDb db, IMedicalObjectStore store,
            IMedicalFileScanner scanner, HttpContext context, IWebHostEnvironment environment,
            ILogger<MedicalFileEndpoints> logger) =>
        {
            if (!IsSecureTransport(context, environment))
                return Results.BadRequest(new { error = "medical_file_upload_requires_https" });

            context.Response.Headers.CacheControl = "no-store, no-cache, must-revalidate";
            context.Response.Headers.Pragma = "no-cache";

            if (!store.IsConfigured)
                return Results.StatusCode(StatusCodes.Status503ServiceUnavailable);

            if (!await TransferSlots.WaitAsync(TimeSpan.FromSeconds(2), context.RequestAborted))
                return Results.StatusCode(StatusCodes.Status429TooManyRequests);
            byte[]? sensitiveUploadBuffer = null;
            try
            {
            var bodySizeFeature = context.Features.Get<IHttpMaxRequestBodySizeFeature>();
            if (bodySizeFeature is { IsReadOnly: false })
                bodySizeFeature.MaxRequestBodySize = MaxFileBytes;

            var clinic = Security.Clinic(user);
            var actor = Security.Actor(user);
            if (!await db.Patients.AnyAsync(
                p => p.TenantId == clinic.ToString("D") && p.Id == patientId,
                context.RequestAborted))
                return Results.NotFound();

            if (!Guid.TryParse(context.Request.Headers["X-Operation-Id"].ToString(), out var operationId) ||
                operationId == Guid.Empty)
                return Results.BadRequest(new { error = "invalid_operation_id" });

            var fileName = NormalizeFileName(context.Request.Headers["X-File-Name"].ToString());
            if (fileName is null)
                return Results.BadRequest(new { error = "invalid_file_name" });

            if (!context.Request.ContentLength.HasValue || context.Request.ContentLength.Value < 1)
                return Results.StatusCode(StatusCodes.Status411LengthRequired);
            if (context.Request.ContentLength.Value > MaxFileBytes)
                return Results.StatusCode(StatusCodes.Status413PayloadTooLarge);

            var bytes = new byte[(int)context.Request.ContentLength.Value];
            sensitiveUploadBuffer = bytes;
            var offset = 0;
            while (offset < bytes.Length)
            {
                var read = await context.Request.Body.ReadAsync(
                    bytes.AsMemory(offset), context.RequestAborted);
                if (read == 0) break;
                offset += read;
            }
            if (offset != bytes.Length)
                return Results.BadRequest(new { error = "incomplete_upload" });

            var extra = new byte[1];
            var extraRead = await context.Request.Body.ReadAsync(extra.AsMemory(), context.RequestAborted);
            CryptographicOperations.ZeroMemory(extra);
            if (extraRead != 0)
                return Results.StatusCode(StatusCodes.Status413PayloadTooLarge);

            if (!TryDetectContentType(bytes, out var detectedType))
                return Results.BadRequest(new { error = "unsupported_or_invalid_file_signature" });
            if (!IsCompatibleFileName(fileName, detectedType))
                return Results.StatusCode(StatusCodes.Status415UnsupportedMediaType);

            var suppliedType = context.Request.ContentType?.Split(';', 2)[0].Trim().ToLowerInvariant();
            var dicomOctetStream = detectedType == "application/dicom" &&
                                   suppliedType == "application/octet-stream";
            if (suppliedType != detectedType && !dicomOctetStream)
                return Results.StatusCode(StatusCodes.Status415UnsupportedMediaType);

            // Fail closed: no object is persisted or made visible unless ClamAV returns a clean verdict.
            bool clean;
            try
            {
                clean = await scanner.IsCleanAsync(bytes, context.RequestAborted);
            }
            catch (OperationCanceledException) when (context.RequestAborted.IsCancellationRequested)
            {
                throw;
            }
            catch (Exception exception)
            {
                logger.LogError(exception, "Medical file malware scanning is unavailable; upload rejected.");
                return Results.StatusCode(StatusCodes.Status503ServiceUnavailable);
            }
            if (!clean)
                return Results.UnprocessableEntity(new { error = "medical_file_rejected_by_antivirus" });

            var sha256 = Convert.ToHexString(SHA256.HashData(bytes));
            var previous = await db.MedicalFiles.AsNoTracking().FirstOrDefaultAsync(
                f => f.TenantId == clinic.ToString("D") && f.OperationId == operationId,
                context.RequestAborted);
            if (previous is not null)
            {
                if (previous.PatientId != patientId ||
                    previous.ByteLength != bytes.LongLength ||
                    previous.Sha256Hex != sha256 ||
                    previous.OriginalFileName != fileName ||
                    previous.ContentType != detectedType)
                    return Results.Conflict(new { error = "operation_payload_mismatch" });

                return Results.Ok(new { previous.Id, repeated = true });
            }

            // The key is random and contains no clinic ID, patient ID, or original filename.
            var file = new MedicalFile
            {
                Id = Guid.NewGuid(),
                ClinicId = clinic,
                PatientId = patientId,
                UploadedById = actor,
                OperationId = operationId,
                ObjectKey = "medical-files/" + Guid.NewGuid().ToString("N"),
                OriginalFileName = fileName,
                ContentType = detectedType,
                Sha256Hex = sha256,
                ByteLength = bytes.LongLength,
                CreatedAt = DateTimeOffset.UtcNow
            };

            try
            {
                // Register before PUT so ambiguous network failures are compensated too:
                // S3 may have accepted the object even if its response was lost.
                TransactionCompensation.Register(context, ct => store.DeleteAsync(file.ObjectKey, ct));
                await store.PutAsync(file.ObjectKey, bytes, file.ContentType, context.RequestAborted);
                db.MedicalFiles.Add(file);
                Security.Audit(db, user, "medical_file.created", "medical_file", file.Id);
                await db.SaveChangesAsync(context.RequestAborted);
            }
            catch (DbUpdateException)
            {
                return Results.Conflict(new { error = "medical_file_metadata_conflict" });
            }
            catch (OperationCanceledException) when (context.RequestAborted.IsCancellationRequested)
            {
                throw;
            }
            catch (Exception exception)
            {
                logger.LogError(exception, "Medical object upload failed for metadata ID {MedicalFileId}", file.Id);
                return Results.StatusCode(StatusCodes.Status503ServiceUnavailable);
            }

            return Results.Created(
                "/api/v1/patients/" + patientId + "/medical-files/" + file.Id,
                new { file.Id, file.OriginalFileName, file.ContentType, file.ByteLength, file.Sha256Hex, repeated = false });
            }
            finally
            {
                if (sensitiveUploadBuffer is not null)
                    CryptographicOperations.ZeroMemory(sensitiveUploadBuffer);
                TransferSlots.Release();
            }
        }).RequireAuthorization("medical_write").RequireRateLimiting("medical_direct_upload");

        api.MapGet("/patients/{patientId:guid}/medical-files/{fileId:guid}", async (
            Guid patientId, Guid fileId, ClaimsPrincipal user, DentalDb db,
            IMedicalObjectStore store, HttpContext context, IWebHostEnvironment environment,
            ILogger<MedicalFileEndpoints> logger) =>
        {
            if (!IsSecureTransport(context, environment))
                return Results.BadRequest(new { error = "medical_file_download_requires_https" });

            if (!store.IsConfigured)
                return Results.StatusCode(StatusCodes.Status503ServiceUnavailable);

            if (!await TransferSlots.WaitAsync(TimeSpan.FromSeconds(2), context.RequestAborted))
                return Results.StatusCode(StatusCodes.Status429TooManyRequests);
            byte[]? sensitiveDownloadBuffer = null;
            var transferSlotHandedOff = false;
            try
            {
            var clinic = Security.Clinic(user);
            var file = await db.MedicalFiles.AsNoTracking().FirstOrDefaultAsync(
                f => f.TenantId == clinic.ToString("D") &&
                     f.PatientId == patientId && f.Id == fileId,
                context.RequestAborted);
            if (file is null)
                return Results.NotFound();

            byte[] bytes;
            try
            {
                bytes = await store.GetAsync(file.ObjectKey, context.RequestAborted);
                sensitiveDownloadBuffer = bytes;
            }
            catch (OperationCanceledException) when (context.RequestAborted.IsCancellationRequested)
            {
                throw;
            }
            catch (Exception exception)
            {
                logger.LogError(exception, "Medical object read failed for metadata ID {MedicalFileId}", file.Id);
                return Results.StatusCode(StatusCodes.Status503ServiceUnavailable);
            }

            var actualHash = SHA256.HashData(bytes);
            var expectedHash = Convert.FromHexString(file.Sha256Hex);
            if (bytes.LongLength != file.ByteLength ||
                !CryptographicOperations.FixedTimeEquals(actualHash, expectedHash))
            {
                logger.LogCritical("Medical object integrity check failed for metadata ID {MedicalFileId}", file.Id);
                return Results.StatusCode(StatusCodes.Status500InternalServerError);
            }

            Security.Audit(db, user, "medical_file.read", "medical_file", file.Id);
            await db.SaveChangesAsync(context.RequestAborted);
            context.Response.Headers.CacheControl = "no-store, no-cache, must-revalidate";
            context.Response.Headers.Pragma = "no-cache";
            context.Response.Headers["X-Content-Type-Options"] = "nosniff";

            // Hold the transfer slot until ASP.NET finishes writing the response, then zero the bytes.
            var lease = new SensitiveFileBufferLease(bytes);
            TransactionCompensation.Register(context, _ =>
            {
                lease.Dispose();
                return Task.CompletedTask;
            });
            transferSlotHandedOff = true;
            context.Response.OnCompleted(() =>
            {
                lease.Dispose();
                return Task.CompletedTask;
            });
            return new ZeroingFileResult(lease, file.ContentType, file.OriginalFileName);
            }
            finally
            {
                if (!transferSlotHandedOff)
                {
                    if (sensitiveDownloadBuffer is not null)
                        CryptographicOperations.ZeroMemory(sensitiveDownloadBuffer);
                    TransferSlots.Release();
                }
            }
        }).RequireAuthorization("medical");

        return api;
    }
}
