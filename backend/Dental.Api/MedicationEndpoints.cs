using System.Data;
using System.Security.Claims;
using Microsoft.EntityFrameworkCore;
using Npgsql;

namespace Dental.Api;

public static class MedicationRequestRules
{
    public static readonly string[] Priorities = ["routine", "urgent", "asap"];
    public static bool Validate(MedicationRequestInput input, DateTimeOffset now) =>
        input.OperationId != Guid.Empty &&
        !string.IsNullOrWhiteSpace(input.MedicationName) && input.MedicationName.Trim().Length <= 200 &&
        (input.MedicationCode?.Length ?? 0) <= 64 &&
        !string.IsNullOrWhiteSpace(input.Strength) && input.Strength.Trim().Length <= 80 &&
        !string.IsNullOrWhiteSpace(input.Form) && input.Form.Trim().Length <= 80 &&
        !string.IsNullOrWhiteSpace(input.Dose) && input.Dose.Trim().Length <= 120 &&
        !string.IsNullOrWhiteSpace(input.Route) && input.Route.Trim().Length <= 80 &&
        !string.IsNullOrWhiteSpace(input.Frequency) && input.Frequency.Trim().Length <= 120 &&
        input.DurationDays is >= 1 and <= 365 &&
        input.Quantity > 0 && input.Quantity <= 10000 &&
        input.Quantity == decimal.Round(input.Quantity, 3) &&
        !string.IsNullOrWhiteSpace(input.QuantityUnit) && input.QuantityUnit.Trim().Length <= 24 &&
        input.RefillsAllowed is >= 0 and <= 12 &&
        (input.Instructions?.Length ?? 0) <= 1000 &&
        Priorities.Contains(input.Priority?.Trim().ToLowerInvariant()) &&
        (input.ValidUntil is null || input.ValidUntil.Value > now);

    public static bool CanSign(MedicationRequest request, DateTimeOffset now) =>
        request.Status == "draft" && (request.ValidUntil is null || request.ValidUntil.Value > now);
    public static bool CanPrint(MedicationRequest request, DateTimeOffset now) =>
        request.Status == "active" && request.SignedAt is not null &&
        (request.ValidUntil is null || request.ValidUntil.Value > now);
    public static bool CanReplay(MedicationRequest stored, Guid patientId, Guid actorId) =>
        stored.PatientId == patientId && stored.PrescriberId == actorId;
    public static bool CanManage(MedicationRequest request, Guid actorId, bool isOwner) =>
        request.PrescriberId == actorId || isOwner;
    public static bool CanCancel(string status) => status is "draft" or "active" or "on_hold";
    public static bool Matches(MedicationRequest stored, MedicationRequestInput input) =>
        stored.OperationId == input.OperationId &&
        stored.MedicationCode == Normalize(input.MedicationCode) &&
        stored.MedicationName == input.MedicationName.Trim() &&
        stored.Strength == input.Strength.Trim() &&
        stored.Form == input.Form.Trim() &&
        stored.Dose == input.Dose.Trim() &&
        stored.Route == input.Route.Trim() &&
        stored.Frequency == input.Frequency.Trim() &&
        stored.DurationDays == input.DurationDays &&
        stored.Quantity == input.Quantity &&
        stored.QuantityUnit == input.QuantityUnit.Trim() &&
        stored.RefillsAllowed == input.RefillsAllowed &&
        stored.Instructions == (input.Instructions?.Trim() ?? "") &&
        stored.Priority == input.Priority.Trim().ToLowerInvariant() &&
        stored.SubstitutionAllowed == input.SubstitutionAllowed &&
        stored.ValidUntil == input.ValidUntil;
    private static string? Normalize(string? value) =>
        string.IsNullOrWhiteSpace(value) ? null : value.Trim();
}

public static class MedicationRequestEndpoints
{
    public static IEndpointRouteBuilder MapMedicationRequests(this IEndpointRouteBuilder routes)
    {
        routes.MapGet("patients/{patientId:guid}/medication-requests", async (
            Guid patientId, ClaimsPrincipal user, DentalDb db) =>
        {
            var clinicId = Security.Clinic(user);
            var tenant = clinicId.ToString("D");
            var patient = await db.Patients.AsNoTracking()
                .Where(p => p.TenantId == tenant && p.Id == patientId)
                .Select(p => new { p.Id, p.Name }).FirstOrDefaultAsync();
            if (patient is null) return Results.NotFound();
            var requests = await db.MedicationRequests.AsNoTracking()
                .Where(x => x.TenantId == tenant && x.PatientId == patientId)
                .OrderByDescending(x => x.AuthoredAt).Take(100)
                .Select(x => new {
                    x.Id, x.MedicationCode, x.MedicationName, x.Strength, x.Form,
                    x.Dose, x.Route, x.Frequency, x.DurationDays, x.Quantity,
                    x.QuantityUnit, x.RefillsAllowed, x.Instructions, x.Intent,
                    x.Priority, x.SubstitutionAllowed, x.Status, x.StatusReason,
                    x.AuthoredAt, x.ValidUntil, x.SignedAt, x.Version
                }).ToListAsync();
            Security.Audit(db, user, "medication_requests.read", "patient", patientId);
            await db.SaveChangesAsync();
            return Results.Ok(requests);
        }).RequireAuthorization("medical");

        routes.MapPost("patients/{patientId:guid}/medication-requests", async (
            Guid patientId, MedicationRequestInput input, ClaimsPrincipal user, DentalDb db) =>
        {
            var now = DateTimeOffset.UtcNow;
            if (!MedicationRequestRules.Validate(input, now))
                return Results.BadRequest(new { error = "invalid_medication_request" });
            var clinicId = Security.Clinic(user);
            var tenant = clinicId.ToString("D");
            if (!await db.Patients.AnyAsync(p => p.TenantId == tenant && p.Id == patientId))
                return Results.NotFound();
            var existing = await db.MedicationRequests.AsNoTracking()
                .FirstOrDefaultAsync(x => x.TenantId == tenant && x.OperationId == input.OperationId);
            if (existing is not null)
            {
                // An idempotent replay is bound to the original patient AND prescriber.
                // Do not disclose another prescriber's request through a reused operation UUID.
                if (!MedicationRequestRules.CanReplay(existing, patientId, Security.Actor(user)) ||
                    !MedicationRequestRules.Matches(existing, input))
                    return Results.Conflict(new { error = "operation_payload_mismatch" });
                return Results.Ok(new { existing.Id, existing.Status, existing.Version, repeated = true });
            }
            var request = new MedicationRequest {
                ClinicId = clinicId, PatientId = patientId, PrescriberId = Security.Actor(user),
                OperationId = input.OperationId,
                MedicationCode = string.IsNullOrWhiteSpace(input.MedicationCode) ? null : input.MedicationCode.Trim(),
                MedicationName = input.MedicationName.Trim(), Strength = input.Strength.Trim(),
                Form = input.Form.Trim(), Dose = input.Dose.Trim(), Route = input.Route.Trim(),
                Frequency = input.Frequency.Trim(), DurationDays = input.DurationDays,
                Quantity = input.Quantity, QuantityUnit = input.QuantityUnit.Trim(),
                RefillsAllowed = input.RefillsAllowed, Instructions = input.Instructions?.Trim() ?? "",
                Intent = "order", Priority = input.Priority.Trim().ToLowerInvariant(),
                SubstitutionAllowed = input.SubstitutionAllowed, Status = "draft",
                AuthoredAt = now, ValidUntil = input.ValidUntil, CreatedAt = now, UpdatedAt = now
            };
            db.MedicationRequests.Add(request);
            Security.Audit(db, user, "medication_request.created", "medication_request", request.Id);
            try { await db.SaveChangesAsync(); }
            catch (DbUpdateException exception) when (
                exception.InnerException is PostgresException postgres && postgres.SqlState == "23505")
            { return Results.Conflict(new { error = "operation_conflict_retry" }); }
            return Results.Created("/api/v1/medication-requests/" + request.Id,
                new { request.Id, request.Status, request.Version, repeated = false });
        }).RequireAuthorization("medical_write")
          .WithMetadata(new TenantTransactionMetadata(IsolationLevel.Serializable));

        routes.MapPost("medication-requests/{id:guid}/sign", async (
            Guid id, SignMedicationRequest input, ClaimsPrincipal user, DentalDb db) =>
        {
            if (input.Version < 1) return Results.BadRequest(new { error = "invalid_version" });
            var clinicId = Security.Clinic(user);
            var tenant = clinicId.ToString("D");
            var actorId = Security.Actor(user);
            var request = await db.MedicationRequests.FirstOrDefaultAsync(x => x.TenantId == tenant && x.Id == id);
            if (request is null) return Results.NotFound();
            if (request.PrescriberId != actorId) return Results.Forbid();
            if (request.Status == "active" && request.SignedAt is not null)
                return Results.Ok(new { request.Id, request.Status, request.Version, repeated = true });
            if (request.Version != input.Version) return Results.Conflict(new { error = "stale_version" });
            var now = DateTimeOffset.UtcNow;
            if (!MedicationRequestRules.CanSign(request, now))
                return Results.Conflict(new { error = request.ValidUntil.HasValue && request.ValidUntil.Value <= now ? "prescription_expired" : "invalid_transition" });
            request.Status = "active";
            request.SignedAt = now;
            request.StatusReason = null;
            request.Version++;
            request.UpdatedAt = now;
            Security.Audit(db, user, "medication_request.signed", "medication_request", request.Id);
            try { await db.SaveChangesAsync(); }
            catch (DbUpdateConcurrencyException) { return Results.Conflict(new { error = "concurrent_update" }); }
            return Results.Ok(new { request.Id, request.Status, request.Version, repeated = false });
        }).RequireAuthorization("medical_write")
          .WithMetadata(new TenantTransactionMetadata(IsolationLevel.Serializable));

        routes.MapPost("medication-requests/{id:guid}/cancel", async (
            Guid id, CancelMedicationRequest input, ClaimsPrincipal user, DentalDb db) =>
        {
            if (input.Version < 1 || string.IsNullOrWhiteSpace(input.Reason) ||
                input.Reason.Trim().Length is < 5 or > 500)
                return Results.BadRequest(new { error = "invalid_cancellation" });
            var clinicId = Security.Clinic(user);
            var tenant = clinicId.ToString("D");
            var actorId = Security.Actor(user);
            var request = await db.MedicationRequests.FirstOrDefaultAsync(x => x.TenantId == tenant && x.Id == id);
            if (request is null) return Results.NotFound();
            var reason = input.Reason.Trim();
            // Authorize before returning an idempotent result; otherwise any writer who
            // knows the request ID and reason could probe another prescriber's cancellation.
            if (!MedicationRequestRules.CanManage(request, actorId, user.IsInRole(Roles.Owner)))
                return Results.Forbid();
            if (request.Status == "cancelled" && request.StatusReason == reason)
                return Results.Ok(new { request.Id, request.Status, request.Version, repeated = true });
            if (request.Version != input.Version) return Results.Conflict(new { error = "stale_version" });
            if (!MedicationRequestRules.CanCancel(request.Status))
                return Results.Conflict(new { error = "invalid_transition" });
            request.Status = "cancelled";
            request.StatusReason = reason;
            request.Version++;
            request.UpdatedAt = DateTimeOffset.UtcNow;
            Security.Audit(db, user, "medication_request.cancelled", "medication_request", request.Id);
            try { await db.SaveChangesAsync(); }
            catch (DbUpdateConcurrencyException) { return Results.Conflict(new { error = "concurrent_update" }); }
            return Results.Ok(new { request.Id, request.Status, request.Version, repeated = false });
        }).RequireAuthorization("medical_write")
          .WithMetadata(new TenantTransactionMetadata(IsolationLevel.Serializable));

        routes.MapGet("medication-requests/{id:guid}/print-data", async (
            Guid id, ClaimsPrincipal user, DentalDb db) =>
        {
            var clinicId = Security.Clinic(user);
            var tenant = clinicId.ToString("D");
            var request = await db.MedicationRequests.AsNoTracking()
                .FirstOrDefaultAsync(x => x.TenantId == tenant && x.Id == id);
            if (request is null) return Results.NotFound();
            var now = DateTimeOffset.UtcNow;
            if (!MedicationRequestRules.CanPrint(request, now))
                return Results.Conflict(new {
                    error = request.ValidUntil is { } expiry && expiry <= now
                        ? "prescription_expired"
                        : "prescription_not_active"
                });
            var patient = await db.Patients.AsNoTracking().Where(x => x.TenantId == tenant && x.Id == request.PatientId)
                .Select(x => new { x.Name }).FirstOrDefaultAsync();
            var prescriber = await db.Staff.AsNoTracking().Where(x => x.TenantId == tenant && x.Id == request.PrescriberId)
                .Select(x => new { x.Name }).FirstOrDefaultAsync();
            var clinic = await db.Clinics.AsNoTracking().Where(x => x.Id == clinicId)
                .Select(x => new { x.Name }).FirstOrDefaultAsync();
            if (patient is null || prescriber is null || clinic is null) return Results.NotFound();
            Security.Audit(db, user, "medication_request.print_projection_read", "medication_request", request.Id);
            await db.SaveChangesAsync();
            return Results.Ok(new {
                documentType = "prescription",
                documentReference = "RX-" + request.Id.ToString("N")[..12].ToUpperInvariant(),
                clinicName = clinic.Name, patientName = patient.Name, prescriberName = prescriber.Name,
                request.MedicationName, request.MedicationCode, request.Strength, request.Form,
                request.Dose, request.Route, request.Frequency, request.DurationDays, request.Quantity,
                request.QuantityUnit, request.RefillsAllowed, request.Instructions,
                request.AuthoredAt, request.ValidUntil, request.SignedAt
            });
        }).RequireAuthorization("medical");
        return routes;
    }
}

public sealed record MedicationRequestInput(
    Guid OperationId, string? MedicationCode, string MedicationName, string Strength,
    string Form, string Dose, string Route, string Frequency, int DurationDays,
    decimal Quantity, string QuantityUnit, int RefillsAllowed, string? Instructions,
    string Priority, bool SubstitutionAllowed, DateTimeOffset? ValidUntil = null);
public sealed record SignMedicationRequest(int Version);
public sealed record CancelMedicationRequest(int Version, string Reason);
