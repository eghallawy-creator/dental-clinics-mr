using System.Data;
using System.Globalization;
using System.Security.Claims;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Encodings.Web;
using Microsoft.AspNetCore.RateLimiting;
using Microsoft.EntityFrameworkCore;
using Microsoft.IdentityModel.Tokens;
using Npgsql;

namespace Dental.Api;

public sealed record SyncUploadRequest(
    string ClientId,
    Guid DeviceId,
    long IssuedAt,
    string Nonce,
    string BatchHash,
    string Proof,
    List<SyncUploadOperation> Operations);

public sealed record SyncUploadOperation(
    int OpId,
    Guid OperationId,
    string Op,
    string Table,
    string Id,
    Dictionary<string, JsonElement>? Data,
    Dictionary<string, JsonElement>? PreviousValues);

/// <summary>
/// Strictly allowlisted transactional upload lane. Patient demographics support
/// create/update; clinical visits are append-only and attributed to the current
/// authenticated owner/dentist. Other clinical tables remain download-only.
/// </summary>
public static class PowerSyncSyncUploadEndpoints
{
    private static readonly JsonSerializerOptions CanonicalJsonOptions = new()
    {
        Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping
    };

    // Keep receipt hashing stable for already-recorded operations. The separate
    // proof hash uses relaxed JSON escaping so Dart/Python clients can reproduce it.
    private static string PayloadHash(SyncUploadOperation operation)
    {
        var canonical = JsonSerializer.Serialize(new
        {
            operation.OperationId,
            operation.Op,
            operation.Table,
            operation.Id,
            Data = operation.Data?.OrderBy(x => x.Key)
                .ToDictionary(x => x.Key, x => x.Value),
            PreviousValues = operation.PreviousValues?.OrderBy(x => x.Key)
                .ToDictionary(x => x.Key, x => x.Value)
        });
        return Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(canonical)));
    }

    private static string ProofPayloadHash(SyncUploadOperation operation)
    {
        var canonical = JsonSerializer.Serialize(new
        {
            operation.OpId,
            operation.OperationId,
            operation.Op,
            operation.Table,
            operation.Id,
            Data = operation.Data?.OrderBy(x => x.Key, StringComparer.Ordinal)
                .ToDictionary(x => x.Key, x => x.Value, StringComparer.Ordinal),
            PreviousValues = operation.PreviousValues?.OrderBy(x => x.Key, StringComparer.Ordinal)
                .ToDictionary(x => x.Key, x => x.Value, StringComparer.Ordinal)
        }, CanonicalJsonOptions);
        return Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(canonical)));
    }

    private static string ComputeBatchHash(IEnumerable<SyncUploadOperation> operations)
    {
        var hashes = operations.Select(ProofPayloadHash);
        return Convert.ToHexString(SHA256.HashData(
            Encoding.UTF8.GetBytes(string.Join("\n", hashes))));
    }

    private static string UploadProofMessage(
        Guid clinicId,
        Guid actorId,
        Guid deviceId,
        Guid clientId,
        long issuedAt,
        string nonce,
        string batchHash) =>
        $"dental-sync-upload-v1\n{clinicId:D}\n{actorId:D}\n{deviceId:D}\n{clientId:D}\n{issuedAt}\n{nonce}\n{batchHash}";

    private static bool VerifyDeviceProof(
        TrustedDevice device,
        Guid clinicId,
        Guid actorId,
        Guid clientId,
        SyncUploadRequest input,
        IConfiguration configuration)
    {
        byte[]? secret = null;
        byte[]? nonceBytes = null;
        byte[]? suppliedProof = null;
        byte[]? expectedProof = null;
        byte[]? suppliedBatchHash = null;
        byte[]? expectedBatchHash = null;
        try
        {
            nonceBytes = Base64UrlEncoder.DecodeBytes(input.Nonce);
            suppliedProof = Base64UrlEncoder.DecodeBytes(input.Proof);
            if (nonceBytes.Length is < 16 or > 32 || suppliedProof.Length != 32)
                return false;

            suppliedBatchHash = Convert.FromHexString(input.BatchHash);
            expectedBatchHash = Convert.FromHexString(ComputeBatchHash(input.Operations));
            if (!CryptographicOperations.FixedTimeEquals(suppliedBatchHash, expectedBatchHash))
                return false;

            secret = DeviceSecretProtector.Unprotect(device, configuration);
            using var hmac = new HMACSHA256(secret);
            expectedProof = hmac.ComputeHash(Encoding.UTF8.GetBytes(UploadProofMessage(
                clinicId, actorId, input.DeviceId, clientId,
                input.IssuedAt, input.Nonce, input.BatchHash.ToUpperInvariant())));
            return CryptographicOperations.FixedTimeEquals(expectedProof, suppliedProof);
        }
        catch (Exception exception) when (exception is FormatException or ArgumentException)
        {
            return false;
        }
        finally
        {
            if (secret is not null) CryptographicOperations.ZeroMemory(secret);
            if (nonceBytes is not null) CryptographicOperations.ZeroMemory(nonceBytes);
            if (suppliedProof is not null) CryptographicOperations.ZeroMemory(suppliedProof);
            if (expectedProof is not null) CryptographicOperations.ZeroMemory(expectedProof);
            if (suppliedBatchHash is not null) CryptographicOperations.ZeroMemory(suppliedBatchHash);
            if (expectedBatchHash is not null) CryptographicOperations.ZeroMemory(expectedBatchHash);
        }
    }

    private static string? ReadString(Dictionary<string, JsonElement>? values, string key)
    {
        if (values == null || !values.TryGetValue(key, out var value)) return null;
        return value.ValueKind == JsonValueKind.String ? value.GetString() : null;
    }

    private static int? ReadInt(Dictionary<string, JsonElement>? values, string key)
    {
        if (values == null || !values.TryGetValue(key, out var value)) return null;
        return value.ValueKind == JsonValueKind.Number && value.TryGetInt32(out var number)
            ? number : null;
    }

    private static bool HasOnlyKeys(Dictionary<string, JsonElement>? values, params string[] allowed)
    {
        if (values is null) return true;
        var allowedSet = new HashSet<string>(allowed, StringComparer.Ordinal);
        return values.Keys.All(allowedSet.Contains);
    }

    private static bool HasRequiredString(Dictionary<string, JsonElement>? values, string key) =>
        values is not null && values.TryGetValue(key, out var value) &&
        value.ValueKind == JsonValueKind.String;

    private static bool IsOptionalString(Dictionary<string, JsonElement>? values, string key) =>
        values is null || !values.TryGetValue(key, out var value) ||
        value.ValueKind is JsonValueKind.String or JsonValueKind.Null;

    private static bool IsOptionalInt(Dictionary<string, JsonElement>? values, string key) =>
        values is null || !values.TryGetValue(key, out var value) ||
        (value.ValueKind == JsonValueKind.Number && value.TryGetInt32(out _));

    private static bool IsOptionalNullableInt(Dictionary<string, JsonElement>? values, string key) =>
        values is null || !values.TryGetValue(key, out var value) ||
        value.ValueKind == JsonValueKind.Null ||
        (value.ValueKind == JsonValueKind.Number && value.TryGetInt32(out _));

    private static bool HasRequiredInt(Dictionary<string, JsonElement>? values, string key) =>
        values is not null && values.TryGetValue(key, out var value) &&
        value.ValueKind == JsonValueKind.Number && value.TryGetInt32(out _);

    private static object PatientSnapshot(Patient patient) => new
    {
        patient.Id, patient.Name, patient.Phone, patient.Version, patient.UpdatedAt
    };

    public static IEndpointRouteBuilder MapPowerSyncSyncUpload(this IEndpointRouteBuilder routes)
    {
        routes.MapPost("/api/v1/sync/upload", async (
            SyncUploadRequest? input,
            HttpContext context,
            ClaimsPrincipal user,
            DentalDb db,
            IConfiguration configuration) =>
        {
            if (!DeviceEndpoints.IsSecureTransport(context))
                return Results.BadRequest(new { error = "sync_upload_requires_https" });
            context.Response.Headers.CacheControl = "no-store, no-cache, max-age=0";
            context.Response.Headers.Pragma = "no-cache";

            if (input is null ||
                !Guid.TryParse(input.ClientId, out var clientId) ||
                clientId == Guid.Empty ||
                input.DeviceId == Guid.Empty ||
                input.IssuedAt <= 0 ||
                string.IsNullOrWhiteSpace(input.Nonce) || input.Nonce.Length > 64 ||
                string.IsNullOrWhiteSpace(input.BatchHash) || input.BatchHash.Length != 64 ||
                string.IsNullOrWhiteSpace(input.Proof) || input.Proof.Length > 128 ||
                input.Operations == null ||
                input.Operations.Count is < 1 or > 100 ||
                input.Operations.Any(x => x is null || x.OpId < 1 ||
                    x.OperationId == Guid.Empty ||
                    string.IsNullOrWhiteSpace(x.Op) || x.Op.Length > 8 ||
                    string.IsNullOrWhiteSpace(x.Table) || x.Table.Length > 64 ||
                    string.IsNullOrWhiteSpace(x.Id) || x.Id.Length > 64) ||
                input.Operations.Select(x => x.OpId).Distinct().Count() != input.Operations.Count ||
                input.Operations.Select(x => x.OperationId).Distinct().Count() != input.Operations.Count)
                return Results.BadRequest(new { error = "invalid_sync_batch" });

            var batchPayloadBytes = 0;
            foreach (var operation in input.Operations)
            {
                var dataBytes = operation.Data is null ? 0 :
                    Encoding.UTF8.GetByteCount(JsonSerializer.Serialize(operation.Data));
                var previousBytes = operation.PreviousValues is null ? 0 :
                    Encoding.UTF8.GetByteCount(JsonSerializer.Serialize(operation.PreviousValues));
                if (dataBytes > 64 * 1024 || previousBytes > 16 * 1024)
                    return Results.Json(new { error = "sync_operation_too_large" },
                        statusCode: StatusCodes.Status413PayloadTooLarge);
                batchPayloadBytes += dataBytes + previousBytes;
                if (batchPayloadBytes > 1024 * 1024)
                    return Results.Json(new { error = "sync_batch_too_large" },
                        statusCode: StatusCodes.Status413PayloadTooLarge);
            }

            var clinicId = Security.Clinic(user);
            var clinic = clinicId.ToString("D");
            var actorId = Security.Actor(user);

            // Re-check active staff and clinic state at upload time. A still-valid
            // API JWT must not keep write access after staff/device/clinic revocation.
            var activeStaff = await db.Staff.AsNoTracking().FirstOrDefaultAsync(x =>
                x.Id == actorId && x.TenantId == clinic && x.Active);
            var activeClinic = await db.Clinics.AsNoTracking().AnyAsync(x =>
                x.Id == clinicId && x.Status == ClinicStatuses.Active);
            if (activeStaff is null ||
                !PowerSyncTokenService.CanSyncRole(activeStaff.Role) ||
                !activeClinic)
                return Results.Forbid();

            var activeDevice = await db.TrustedDevices.FirstOrDefaultAsync(x =>
                x.TenantId == clinic && x.UserId == actorId &&
                x.DeviceId == input.DeviceId && x.Active);
            if (activeDevice is null)
                return Results.Json(new { error = "device_not_active" },
                    statusCode: StatusCodes.Status403Forbidden);

            var nowUnixSeconds = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
            if (input.IssuedAt < nowUnixSeconds - 120 ||
                input.IssuedAt > nowUnixSeconds + 120 ||
                !VerifyDeviceProof(activeDevice, clinicId, actorId, clientId, input, configuration))
                return Results.Json(new { error = "device_proof_invalid" },
                    statusCode: StatusCodes.Status403Forbidden);

            var conflicts = new List<object>();
            var results = new List<object>();

            await using var transaction =
                await db.Database.BeginTransactionAsync(IsolationLevel.Serializable);

            try
            {
                foreach (var operation in input.Operations)
                {
                    if (operation.Table is not ("patients" or "visits"))
                        return Results.UnprocessableEntity(new
                        {
                            error = "sync_table_not_writable",
                            table = operation.Table,
                            opId = operation.OpId
                        });

                    if (operation.Table == "visits" &&
                        activeStaff.Role is not (Roles.Owner or Roles.Dentist))
                        return Results.Forbid();

                    if (operation.Table == "visits" && operation.Op != "PUT")
                        return Results.UnprocessableEntity(new
                        {
                            error = "sync_visit_operation_not_supported",
                            operation = operation.Op,
                            table = operation.Table,
                            opId = operation.OpId
                        });

                    if (operation.Op is not ("PUT" or "PATCH"))
                        return Results.UnprocessableEntity(new
                        {
                            error = "sync_operation_not_supported",
                            operation = operation.Op,
                            table = operation.Table,
                            opId = operation.OpId
                        });

                    if (operation.Table == "patients" && operation.Op == "PUT" &&
                        (operation.Data is null ||
                         !HasOnlyKeys(operation.Data, "operation_id", "name", "phone", "version", "updated_at") ||
                         (operation.PreviousValues is { Count: > 0 }) ||
                         !HasRequiredString(operation.Data, "operation_id") ||
                         !HasRequiredString(operation.Data, "name") ||
                         !IsOptionalString(operation.Data, "phone") ||
                         !IsOptionalInt(operation.Data, "version") ||
                         !IsOptionalString(operation.Data, "updated_at")))
                        return Results.UnprocessableEntity(new
                        {
                            error = "invalid_offline_patient_payload",
                            table = operation.Table, id = operation.Id, opId = operation.OpId
                        });

                    if (operation.Table == "patients" && operation.Op == "PATCH" &&
                        (operation.Data is null || operation.Data.Count == 0 ||
                         !HasOnlyKeys(operation.Data, "name", "phone") ||
                         !HasOnlyKeys(operation.PreviousValues, "version") ||
                         !HasRequiredInt(operation.PreviousValues, "version") ||
                         (operation.Data.ContainsKey("name") &&
                          !HasRequiredString(operation.Data, "name")) ||
                         !IsOptionalString(operation.Data, "phone")))
                        return Results.UnprocessableEntity(new
                        {
                            error = "invalid_offline_patient_patch",
                            table = operation.Table, id = operation.Id, opId = operation.OpId
                        });

                    if (!Guid.TryParse(operation.Id, out var recordId) || recordId == Guid.Empty)
                        return Results.UnprocessableEntity(new
                        {
                            error = "invalid_sync_record_id",
                            table = operation.Table, opId = operation.OpId
                        });

                    var payloadHash = PayloadHash(operation);
                    // Operation UUIDs are unique per clinic, not per device:
                    // restoring a queue on another enrolled device must remain idempotent.
                    var receipt = await db.SyncOperationReceipts.AsNoTracking()
                        .FirstOrDefaultAsync(x =>
                            x.TenantId == clinic &&
                            x.OperationId == operation.OperationId);

                    if (receipt != null)
                    {
                        if (!string.Equals(receipt.PayloadSha256, payloadHash, StringComparison.Ordinal))
                        {
                            conflicts.Add(new
                            {
                                table = operation.Table,
                                id = operation.Id,
                                reason = "operation_id_reused"
                            });
                        }
                        else
                        {
                            results.Add(new { operationId = operation.OperationId, status = "replayed" });
                        }
                        continue;
                    }

                    if (operation.Table == "visits")
                    {
                        if (operation.Data is null ||
                            !HasOnlyKeys(operation.Data, "operation_id", "patient_id", "tooth_fdi", "clinical_note", "occurred_at") ||
                            (operation.PreviousValues is { Count: > 0 }) ||
                            !HasRequiredString(operation.Data, "operation_id") ||
                            !HasRequiredString(operation.Data, "patient_id") ||
                            !HasRequiredString(operation.Data, "clinical_note") ||
                            !HasRequiredString(operation.Data, "occurred_at") ||
                            !IsOptionalNullableInt(operation.Data, "tooth_fdi"))
                            return Results.UnprocessableEntity(new
                            {
                                error = "invalid_offline_visit_payload",
                                table = operation.Table, id = operation.Id, opId = operation.OpId
                            });

                        var visitOperationText = ReadString(operation.Data, "operation_id");
                        var patientIdText = ReadString(operation.Data, "patient_id");
                        var note = ReadString(operation.Data, "clinical_note");
                        var occurredText = ReadString(operation.Data, "occurred_at");
                        var toothFdi = ReadInt(operation.Data, "tooth_fdi");
                        if (!Guid.TryParse(visitOperationText, out var visitOperationId) ||
                            visitOperationId == Guid.Empty ||
                            !Guid.TryParse(patientIdText, out var visitPatientId) ||
                            visitPatientId == Guid.Empty ||
                            string.IsNullOrWhiteSpace(note) || note.Length > 4000 ||
                            (toothFdi.HasValue && !Validation.Tooth(toothFdi.Value)) ||
                            !DateTimeOffset.TryParse(occurredText, CultureInfo.InvariantCulture,
                                DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal, out var occurredAt))
                            return Results.UnprocessableEntity(new
                            {
                                error = "invalid_offline_visit",
                                table = operation.Table, id = operation.Id, opId = operation.OpId
                            });

                        var patientExists = await db.Patients.AnyAsync(x =>
                            x.TenantId == clinic && x.Id == visitPatientId);
                        if (!patientExists)
                        {
                            conflicts.Add(new { table = operation.Table, id = operation.Id, reason = "record_not_found" });
                            continue;
                        }

                        var existingVisit = await db.Visits.FirstOrDefaultAsync(x =>
                            x.TenantId == clinic && x.Id == recordId);
                        var replayed = false;
                        if (existingVisit != null)
                        {
                            if (existingVisit.OperationId != visitOperationId ||
                                existingVisit.PatientId != visitPatientId ||
                                existingVisit.DentistId != actorId ||
                                existingVisit.ToothFdi != toothFdi ||
                                existingVisit.ClinicalNote != note.Trim() ||
                                existingVisit.OccurredAt != occurredAt.ToUniversalTime())
                            {
                                conflicts.Add(new
                                {
                                    table = operation.Table,
                                    id = operation.Id,
                                    reason = "record_id_already_exists"
                                });
                                continue;
                            }
                            replayed = true;
                        }
                        else
                        {
                            var existingOperation = await db.Visits.AsNoTracking().FirstOrDefaultAsync(x =>
                                x.TenantId == clinic && x.OperationId == visitOperationId);
                            if (existingOperation != null)
                            {
                                conflicts.Add(new
                                {
                                    table = operation.Table,
                                    id = operation.Id,
                                    reason = "operation_id_already_used"
                                });
                                continue;
                            }

                            var visit = new Visit
                            {
                                Id = recordId,
                                ClinicId = clinicId,
                                OperationId = visitOperationId,
                                PatientId = visitPatientId,
                                DentistId = actorId,
                                ToothFdi = toothFdi,
                                ClinicalNote = note.Trim(),
                                OccurredAt = occurredAt.ToUniversalTime()
                            };
                            db.Visits.Add(visit);
                            Security.Audit(db, user, "visit.created.offline", "visit", visit.Id);
                        }

                        db.SyncOperationReceipts.Add(new SyncOperationReceipt
                        {
                            ClinicId = clinicId,
                            DeviceId = input.DeviceId,
                            ClientId = clientId,
                            ClientOperationId = operation.OpId,
                            OperationId = operation.OperationId,
                            PayloadSha256 = payloadHash
                        });
                        await db.SaveChangesAsync();
                        results.Add(new { operationId = operation.OperationId, status = replayed ? "replayed" : "applied" });
                        continue;
                    }

                    var patientId = recordId;
                    var patientReplayed = false;
                    if (operation.Op == "PUT")
                    {
                        var operationIdText = ReadString(operation.Data, "operation_id");
                        var name = ReadString(operation.Data, "name");
                        var phone = ReadString(operation.Data, "phone");
                        if (!Guid.TryParse(operationIdText, out var patientOperationId) ||
                            patientOperationId == Guid.Empty ||
                            !Validation.Name(name) || phone?.Length > 40)
                            return Results.UnprocessableEntity(new
                            {
                                error = "invalid_offline_patient",
                                table = operation.Table, id = operation.Id, opId = operation.OpId
                            });

                        var byId = await db.Patients.FirstOrDefaultAsync(x =>
                            x.TenantId == clinic && x.Id == patientId);
                        if (byId != null)
                        {
                            if (byId.OperationId != patientOperationId ||
                                byId.Name != name!.Trim() ||
                                (byId.Phone ?? "") != (phone?.Trim() ?? ""))
                            {
                                conflicts.Add(new
                                {
                                    table = operation.Table, id = operation.Id,
                                    reason = "record_id_already_exists", server = PatientSnapshot(byId)
                                });
                                continue;
                            }
                            patientReplayed = true;
                        }
                        else
                        {
                            var byOperation = await db.Patients.FirstOrDefaultAsync(x =>
                                x.TenantId == clinic && x.OperationId == patientOperationId);
                            if (byOperation != null)
                            {
                                conflicts.Add(new
                                {
                                    table = operation.Table, id = operation.Id,
                                    reason = "operation_id_already_used", server = PatientSnapshot(byOperation)
                                });
                                continue;
                            }

                            var patient = new Patient
                            {
                                Id = patientId,
                                ClinicId = clinicId,
                                OperationId = patientOperationId,
                                Name = name!.Trim(),
                                Phone = phone?.Trim(),
                                Version = 1,
                                UpdatedAt = DateTimeOffset.UtcNow
                            };
                            db.Patients.Add(patient);
                            Security.Audit(db, user, "patient.created.offline", "patient", patient.Id);
                        }
                    }
                    else
                    {
                        var patient = await db.Patients.FirstOrDefaultAsync(x =>
                            x.TenantId == clinic && x.Id == patientId);
                        if (patient == null)
                        {
                            conflicts.Add(new { table = operation.Table, id = operation.Id, reason = "record_not_found" });
                            continue;
                        }

                        var expectedVersion = ReadInt(operation.PreviousValues, "version");
                        if (!expectedVersion.HasValue)
                        {
                            conflicts.Add(new
                            {
                                table = operation.Table, id = operation.Id,
                                reason = "missing_base_version", server = PatientSnapshot(patient)
                            });
                            continue;
                        }
                        if (patient.Version != expectedVersion.Value)
                        {
                            conflicts.Add(new
                            {
                                table = operation.Table, id = operation.Id,
                                reason = "stale_version", server = PatientSnapshot(patient)
                            });
                            continue;
                        }

                        var changed = false;
                        if (operation.Data?.ContainsKey("name") == true)
                        {
                            var name = ReadString(operation.Data, "name");
                            if (!Validation.Name(name))
                                return Results.UnprocessableEntity(new
                                {
                                    error = "invalid_offline_patient_name",
                                    table = operation.Table, id = operation.Id, opId = operation.OpId
                                });
                            patient.Name = name!.Trim();
                            changed = true;
                        }
                        if (operation.Data?.ContainsKey("phone") == true)
                        {
                            var phone = ReadString(operation.Data, "phone");
                            if (phone?.Length > 40)
                                return Results.UnprocessableEntity(new
                                {
                                    error = "invalid_offline_patient_phone",
                                    table = operation.Table, id = operation.Id, opId = operation.OpId
                                });
                            patient.Phone = phone?.Trim();
                            changed = true;
                        }
                        if (!changed)
                            return Results.UnprocessableEntity(new
                            {
                                error = "unsupported_offline_patient_change",
                                table = operation.Table, id = operation.Id, opId = operation.OpId
                            });

                        patient.Version++;
                        patient.UpdatedAt = DateTimeOffset.UtcNow;
                        Security.Audit(db, user, "patient.updated.offline", "patient", patient.Id);
                    }

                    db.SyncOperationReceipts.Add(new SyncOperationReceipt
                    {
                        ClinicId = clinicId,
                        DeviceId = input.DeviceId,
                        ClientId = clientId,
                        ClientOperationId = operation.OpId,
                        OperationId = operation.OperationId,
                        PayloadSha256 = payloadHash
                    });
                    await db.SaveChangesAsync();
                    results.Add(new { operationId = operation.OperationId, status = patientReplayed ? "replayed" : "applied" });
                }

                if (conflicts.Count > 0)
                {
                    await transaction.RollbackAsync();
                    return Results.Conflict(new { error = "sync_conflict", conflicts });
                }

                await transaction.CommitAsync();
                return Results.Ok(new { acceptedCount = input.Operations.Count, results });
            }
            catch (DbUpdateConcurrencyException)
            {
                await transaction.RollbackAsync();
                return Results.Conflict(new { error = "sync_concurrent_update" });
            }
            catch (Exception exception) when (BookingConcurrency.IsRetryable(exception))
            {
                await transaction.RollbackAsync();
                return Results.Conflict(new { error = "sync_retry_same_transaction" });
            }
            catch (DbUpdateException exception) when (
                exception.InnerException is PostgresException postgres &&
                postgres.SqlState == PostgresErrorCodes.UniqueViolation)
            {
                await transaction.RollbackAsync();
                return Results.Conflict(new { error = "sync_retry_same_transaction" });
            }
        }).RequireAuthorization("patient_write")
          .RequireRateLimiting("sync-upload");

        return routes;
    }
}
