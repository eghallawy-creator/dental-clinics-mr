using System.Buffers.Binary;
using System.Security.Claims;
using System.Security.Cryptography;
using Microsoft.EntityFrameworkCore;

namespace Dental.Api;

/// <summary>
/// Experimental PNG attachments with a hard development-only gate. The 256 KiB
/// bytea store is for SYNTHETIC images; never clinical photographs or X-rays.
/// </summary>
public static class SyntheticImageEndpoints
{
    public const int MaxImageBytes = 256 * 1024;
    // Strictly allow one independently generated geometric fixture. This API
    // cannot ingest real patient photographs, even with manual HTTP requests.
    public const string DemoCaption = "SYNTHETIC TEST PATTERN - NO PATIENT DATA";
    private const string DemoPngSha256 =
        "0CA63A48A21B40573A1F67BD5875AD4A1E30775F8E774A99E251D89D14DD0E3E";

    private static bool Enabled(IHostEnvironment env, IConfiguration config) =>
        env.IsDevelopment() && config["DENTAL_DEMO_SCHEMA"] == "true";

    /// <summary>
    /// Narrow lab validation, not a malware scanner or a production image decoder.
    /// Reject unsupported content, mismatched magic bytes, and oversized PNGs.
    /// </summary>
    public static bool TryPrepare(CreateSyntheticImage input, out byte[] bytes, out string sha256)
    {
        bytes = [];
        sha256 = "";
        if (input.OperationId == Guid.Empty ||
            input.MimeType != "image/png" ||
            string.IsNullOrWhiteSpace(input.Base64Data) ||
            input.Base64Data.Length > 350000 ||
            input.Caption?.Trim() != DemoCaption)
            return false;
        try { bytes = Convert.FromBase64String(input.Base64Data); }
        catch (FormatException) { return false; }

        if (!ValidPng(bytes)) { bytes = []; return false; }
        sha256 = Convert.ToHexString(SHA256.HashData(bytes));
        if (sha256 != DemoPngSha256)
        {
            bytes = [];
            sha256 = "";
            return false;
        }
        return true;
    }

    private static bool ValidPng(byte[] bytes)
    {
        ReadOnlySpan<byte> signature = [137,80,78,71,13,10,26,10];
        if (bytes.Length < 45 || bytes.Length > MaxImageBytes ||
            !bytes.AsSpan(0,8).SequenceEqual(signature))
            return false;
        if (BinaryPrimitives.ReadInt32BigEndian(bytes.AsSpan(8,4)) != 13 ||
            !bytes.AsSpan(12,4).SequenceEqual("IHDR"u8))
            return false;
        var width = BinaryPrimitives.ReadInt32BigEndian(bytes.AsSpan(16,4));
        var height = BinaryPrimitives.ReadInt32BigEndian(bytes.AsSpan(20,4));
        // Prevent implausibly large decompression targets. Full decoding and
        // EXIF/metadata stripping remain future production requirements.
        if (width is < 1 or > 2048 || height is < 1 or > 2048)
            return false;
        return bytes.AsSpan(bytes.Length-12,4).SequenceEqual(new byte[4]) &&
               bytes.AsSpan(bytes.Length-8,4).SequenceEqual("IEND"u8);
    }

    public static IEndpointRouteBuilder MapSyntheticImages(this IEndpointRouteBuilder routes)
    {
        const string patientPath = "/api/v1/demo/patients/{patientId:guid}/images";

        routes.MapGet(patientPath, async (
            Guid patientId, ClaimsPrincipal user, DentalDb db,
            IHostEnvironment env, IConfiguration config) =>
        {
            if (!Enabled(env,config)) return Results.NotFound();
            var clinic=Security.Clinic(user);
            if (!await db.Patients.AnyAsync(p=>p.TenantId==clinic.ToString("D")&&p.Id==patientId))
                return Results.NotFound();

            // Never include image bytes in metadata listings.
            var items=await db.SyntheticPatientImages.AsNoTracking()
                .Where(i=>i.TenantId==clinic.ToString("D")&&i.PatientId==patientId)
                .OrderByDescending(i=>i.CreatedAt).Take(50)
                .Select(i=>new{i.Id,i.Caption,i.MimeType,i.ByteLength,i.Sha256Hex,i.CreatedAt})
                .ToListAsync();
            Security.Audit(db,user,"synthetic_images.list","patient",patientId);
            await db.SaveChangesAsync();
            return Results.Ok(items);
        }).RequireAuthorization("medical");

        routes.MapGet(patientPath + "/{id:guid}", async (
            Guid patientId, Guid id, ClaimsPrincipal user, DentalDb db,
            HttpContext context, IHostEnvironment env, IConfiguration config) =>
        {
            if (!Enabled(env,config)) return Results.NotFound();
            var clinic=Security.Clinic(user);
            var image=await db.SyntheticPatientImages.AsNoTracking()
                .Where(i=>i.TenantId==clinic.ToString("D")&&i.PatientId==patientId&&i.Id==id)
                .Select(i=>new{i.Id,i.Caption,i.MimeType,i.PngBytes,i.Sha256Hex})
                .FirstOrDefaultAsync();
            if (image==null) return Results.NotFound();
            context.Response.Headers.CacheControl="no-store";
            context.Response.Headers["X-Content-Type-Options"]="nosniff";
            Security.Audit(db,user,"synthetic_image.read","synthetic_image",id);
            await db.SaveChangesAsync();
            return Results.Ok(new {
                image.Id,image.Caption,image.MimeType,image.Sha256Hex,
                Base64Data=Convert.ToBase64String(image.PngBytes)
            });
        }).RequireAuthorization("medical");

        routes.MapPost(patientPath, async (
            Guid patientId, CreateSyntheticImage input, ClaimsPrincipal user,
            DentalDb db, IHostEnvironment env, IConfiguration config) =>
        {
            if (!Enabled(env,config)) return Results.NotFound();
            var clinic=Security.Clinic(user);
            if (!await db.Patients.AnyAsync(p=>p.TenantId==clinic.ToString("D")&&p.Id==patientId))
                return Results.NotFound();

            var caption=input.Caption?.Trim()??"";
            var previous=await db.SyntheticPatientImages.AsNoTracking()
                .FirstOrDefaultAsync(i=>i.TenantId==clinic.ToString("D")&&i.OperationId==input.OperationId);
            // A reused operation UUID with changed or malformed data must be
            // a conflict, not silently retried or saved as a different photo.
            if (!TryPrepare(input,out var bytes,out var sha256))
            {
                if (previous==null)
                    return Results.BadRequest(new{error="invalid_synthetic_png"});
                return Results.Conflict(new{error="operation_payload_mismatch"});
            }
            if (previous!=null)
            {
                if (previous.PatientId!=patientId || previous.Sha256Hex!=sha256 ||
                    previous.Caption!=caption || previous.MimeType!=input.MimeType)
                    return Results.Conflict(new{error="operation_payload_mismatch"});
                return Results.Ok(new{previous.Id,repeated=true});
            }

            var image=new SyntheticPatientImage {
                ClinicId=clinic,PatientId=patientId,AuthorId=Security.Actor(user),
                OperationId=input.OperationId,Caption=caption,MimeType="image/png",
                PngBytes=bytes,ByteLength=bytes.Length,Sha256Hex=sha256
            };
            db.SyntheticPatientImages.Add(image);
            Security.Audit(db,user,"synthetic_image.created","synthetic_image",image.Id);
            try {await db.SaveChangesAsync();}
            catch (DbUpdateException e) when (BookingConcurrency.IsRetryable(e))
            {
                return Results.Conflict(new{error="concurrent_upload_retry"});
            }
            return Results.Created("/api/v1/demo/patients/"+patientId+"/images",
                new{image.Id,repeated=false});
        }).RequireAuthorization("medical_write");
        return routes;
    }
}

public sealed record CreateSyntheticImage(
    Guid OperationId,string MimeType,string Base64Data,string? Caption);
