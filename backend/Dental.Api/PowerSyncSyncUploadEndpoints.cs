using System.Data;
using System.Security.Claims;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;

namespace Dental.Api;

public sealed record SyncUploadRequest(string ClientId, Guid DeviceId, List<SyncUploadOperation> Operations);

public sealed record SyncUploadOperation(
    int OpId,
    string Op,
    string Table,
    string Id,
    Dictionary<string, JsonElement>? Data,
    Dictionary<string, JsonElement>? PreviousValues);

/// <summary>
/// First API-backed upload lane for offline patient-directory edits.
/// Other clinical tables remain download-only until their domain-specific
/// authorization, idempotency and conflict policies are implemented.
/// </summary>
public static class PowerSyncSyncUploadEndpoints
{
    private static string PayloadHash(SyncUploadOperation operation)
    {
        var canonical = JsonSerializer.Serialize(new
        {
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

    private static string? ReadString(
        Dictionary<string, JsonElement>? values, string key)
    {
        if (values == null || !values.TryGetValue(key, out var value))
            return null;
        return value.ValueKind == JsonValueKind.String ? value.GetString() : null;
    }

    private static int? ReadInt(
        Dictionary<string, JsonElement>? values, string key)
    {
        if (values == null || !values.TryGetValue(key, out var value))
            return null;
        return value.ValueKind == JsonValueKind.Number && value.TryGetInt32(out var number)
            ? number
            : null;
    }

    private static bool HasOnlyKeys(
        Dictionary<string, JsonElement>? values,
        params string[] allowed)
    {
        if (values is null) return true;
        var allowedSet = new HashSet<string>(allowed, StringComparer.Ordinal);
        return values.Keys.All(allowedSet.Contains);
    }

    private static bool HasRequiredString(
        Dictionary<string, JsonElement>? values, string key) =>
        values is not null &&
        values.TryGetValue(key, out var value) &&
        value.ValueKind == JsonValueKind.String;

    private static bool IsOptionalString(
        Dictionary<string, JsonElement>? values, string key) =>
        values is null || !values.TryGetValue(key, out var value) ||
        value.ValueKind is JsonValueKind.String or JsonValueKind.Null;

    private static bool IsOptionalInt(
        Dictionary<string, JsonElement>? values, string key) =>
        values is null || !values.TryGetValue(key, out var value) ||
        (value.ValueKind == JsonValueKind.Number && value.TryGetInt32(out _));

    private static bool HasRequiredInt(
        Dictionary<string, JsonElement>? values, string key) =>
        values is not null && values.TryGetValue(key, out var value) &&
        value.ValueKind == JsonValueKind.Number && value.TryGetInt32(out _);

    private static object PatientSnapshot(Patient patient) => new
    {
        patient.Id,
        patient.Name,
        patient.Phone,
        patient.Version,
        patient.UpdatedAt
    };

    public static IEndpointRouteBuilder MapPowerSyncSyncUpload(
        this IEndpointRouteBuilder routes)
    {
        routes.MapPost("/api/v1/sync/upload", async (
            SyncUploadRequest? input,
            HttpContext context,
            ClaimsPrincipal user,
            DentalDb db) =>
        {
            if (!DeviceEndpoints.IsSecureTransport(context))
                return Results.BadRequest(new { error = "sync_upload_requires_https" });
            context.Response.Headers.CacheControl = "no-store, no-cache, max-age=0";
            context.Response.Headers.Pragma = "no-cache";

            if (input is null ||
                !Guid.TryParse(input.ClientId, out var clientId) ||
                clientId == Guid.Empty ||
                input.DeviceId == Guid.Empty ||
                input.Operations == null ||
                input.Operations.Count is < 1 or > 100 ||
                input.Operations.Any(x => x is null || x.OpId < 1 ||
                    string.IsNullOrWhiteSpace(x.Op) || x.Op.Length > 8 ||
                    string.IsNullOrWhiteSpace(x.Table) || x.Table.Length > 64 ||
                    string.IsNullOrWhiteSpace(x.Id) || x.Id.Length > 64) ||
                input.Operations.Select(x => x.OpId).Distinct().Count() != input.Operations.Count)
                return Results.BadRequest(new { error = "invalid_sync_batch" });

            var batchPayloadBytes = 0;
            foreach (var operation in input.Operations)
            {
                var dataBytes = operation.Data is null
                    ? 0
                    : Encoding.UTF8.GetByteCount(JsonSerializer.Serialize(operation.Data));
                var previousBytes = operation.PreviousValues is null
                    ? 0
                    : Encoding.UTF8.GetByteCount(JsonSerializer.Serialize(operation.PreviousValues));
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
            var activeDevice = await db.TrustedDevices.AsNoTracking().AnyAsync(x =>
                x.TenantId == clinic && x.UserId == actorId &&
                x.DeviceId == input.DeviceId && x.Active);
            if (!activeDevice) return Results.Json(new { error = "device_not_active" }, statusCode: StatusCodes.Status403Forbidden);

            var conflicts = new List<object>();

            await using var transaction =
                await db.Database.BeginTransactionAsync(IsolationLevel.Serializable);

            try
            {
                foreach (var operation in input.Operations)
                {
                    // This first upload lane is deliberately narrow. A table
                    // cannot become writable merely by appearing in a client payload.
                    if (!string.Equals(operation.Table, "patients", StringComparison.Ordinal))
                        return Results.UnprocessableEntity(new
                        {
                            error = "sync_table_not_writable",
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

                    if (operation.Op == "PUT" &&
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
                            table = operation.Table,
                            id = operation.Id,
                            opId = operation.OpId
                        });

                    if (operation.Op == "PATCH" &&
                        (operation.Data is null ||
                         operation.Data.Count == 0 ||
                         !HasOnlyKeys(operation.Data, "name", "phone") ||
                         !HasOnlyKeys(operation.PreviousValues, "version") ||
                         !HasRequiredInt(operation.PreviousValues, "version") ||
                         (operation.Data.ContainsKey("name") &&
                          !HasRequiredString(operation.Data, "name")) ||
                         !IsOptionalString(operation.Data, "phone")))
                        return Results.UnprocessableEntity(new
                        {
                            error = "invalid_offline_patient_patch",
                            table = operation.Table,
                            id = operation.Id,
                            opId = operation.OpId
                        });

                    if (!Guid.TryParse(operation.Id, out var patientId) || patientId == Guid.Empty)
                        return Results.UnprocessableEntity(new
                        {
                            error = "invalid_sync_record_id",
                            table = operation.Table,
                            opId = operation.OpId
                        });

                    var payloadHash = PayloadHash(operation);
                    var receipt = await db.SyncOperationReceipts.AsNoTracking()
                        .FirstOrDefaultAsync(x =>
                            x.TenantId == clinic &&
                            x.DeviceId == input.DeviceId &&
                            x.ClientId == clientId &&
                            x.ClientOperationId == operation.OpId);

                    if (receipt != null)
                    {
                        if (!string.Equals(receipt.PayloadSha256, payloadHash,
                            StringComparison.Ordinal))
                        {
                            conflicts.Add(new
                            {
                                table = operation.Table,
                                id = operation.Id,
                                reason = "client_operation_id_reused"
                            });
                        }
                        continue;
                    }

                    if (operation.Op == "PUT")
                    {
                        var operationIdText = ReadString(operation.Data, "operation_id");
                        var name = ReadString(operation.Data, "name");
                        var phone = ReadString(operation.Data, "phone");
                        if (!Guid.TryParse(operationIdText, out var operationId) ||
                            operationId == Guid.Empty ||
                            !Validation.Name(name) ||
                            phone?.Length > 40)
                        {
                            return Results.UnprocessableEntity(new
                            {
                                error = "invalid_offline_patient",
                                table = operation.Table,
                                id = operation.Id,
                                opId = operation.OpId
                            });
                        }

                        var byId = await db.Patients.FirstOrDefaultAsync(x =>
                            x.TenantId == clinic && x.Id == patientId);
                        if (byId != null)
                        {
                            if (byId.OperationId != operationId ||
                                byId.Name != name!.Trim() ||
                                (byId.Phone ?? "") != (phone?.Trim() ?? ""))
                            {
                                conflicts.Add(new
                                {
                                    table = operation.Table,
                                    id = operation.Id,
                                    reason = "record_id_already_exists",
                                    server = PatientSnapshot(byId)
                                });
                                continue;
                            }
                        }
                        else
                        {
                            var byOperation = await db.Patients.FirstOrDefaultAsync(x =>
                                x.TenantId == clinic && x.OperationId == operationId);
                            if (byOperation != null)
                            {
                                conflicts.Add(new
                                {
                                    table = operation.Table,
                                    id = operation.Id,
                                    reason = "operation_id_already_used",
                                    server = PatientSnapshot(byOperation)
                                });
                                continue;
                            }

                            var patient = new Patient
                            {
                                Id = patientId,
                                ClinicId = clinicId,
                                OperationId = operationId,
                                Name = name!.Trim(),
                                Phone = phone?.Trim(),
                                Version = 1,
                                UpdatedAt = DateTimeOffset.UtcNow
                            };
                            db.Patients.Add(patient);
                            Security.Audit(db, user, "patient.created.offline", "patient", patient.Id);
                        }
                    }
                    else if (operation.Op == "PATCH")
                    {
                        var patient = await db.Patients.FirstOrDefaultAsync(x =>
                            x.TenantId == clinic && x.Id == patientId);
                        if (patient == null)
                        {
                            conflicts.Add(new
                            {
                                table = operation.Table,
                                id = operation.Id,
                                reason = "record_not_found"
                            });
                            continue;
                        }

                        var expectedVersion = ReadInt(operation.PreviousValues, "version");
                        if (!expectedVersion.HasValue)
                        {
                            conflicts.Add(new
                            {
                                table = operation.Table,
                                id = operation.Id,
                                reason = "missing_base_version",
                                server = PatientSnapshot(patient)
                            });
                            continue;
                        }
                        if (patient.Version != expectedVersion.Value)
                        {
                            conflicts.Add(new
                            {
                                table = operation.Table,
                                id = operation.Id,
                                reason = "stale_version",
                                server = PatientSnapshot(patient)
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
                                    table = operation.Table,
                                    id = operation.Id,
                                    opId = operation.OpId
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
                                    table = operation.Table,
                                    id = operation.Id,
                                    opId = operation.OpId
                                });
                            patient.Phone = phone?.Trim();
                            changed = true;
                        }
                        if (!changed)
                            return Results.UnprocessableEntity(new
                            {
                                error = "unsupported_offline_patient_change",
                                table = operation.Table,
                                id = operation.Id,
                                opId = operation.OpId
                            });

                        patient.Version++;
                        patient.UpdatedAt = DateTimeOffset.UtcNow;
                        Security.Audit(db, user, "patient.updated.offline", "patient", patient.Id);
                    }
                    else
                    {
                        // Patient deletion is intentionally not exposed by the
                        // offline protocol; retention and clinical audit need a
                        // separately reviewed tombstone workflow.
                        return Results.UnprocessableEntity(new
                        {
                            error = "sync_operation_not_supported",
                            operation = operation.Op,
                            table = operation.Table,
                            opId = operation.OpId
                        });
                    }

                    db.SyncOperationReceipts.Add(new SyncOperationReceipt
                    {
                        ClinicId = clinicId,
                        DeviceId = input.DeviceId,
                        ClientId = clientId,
                        ClientOperationId = operation.OpId,
                        PayloadSha256 = payloadHash
                    });
                    await db.SaveChangesAsync();
                }

                if (conflicts.Count > 0)
                {
                    await transaction.RollbackAsync();
                    return Results.Conflict(new
                    {
                        error = "sync_conflict",
                        conflicts
                    });
                }

                await transaction.CommitAsync();
                return Results.Ok(new { acceptedCount = input.Operations.Count });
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
        }).RequireAuthorization("patient_write");

        return routes;
    }
}
