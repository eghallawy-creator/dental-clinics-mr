using System.Security.Claims;
using Microsoft.EntityFrameworkCore;

namespace Dental.Api;

// Original tenant-scoped implementation informed by OpenDentist's MIT lab-case workflow.
// Clinical material must never be synchronized by the synthetic PowerSync sandbox.
public static class LabCaseRules
{
    public static readonly string[] Statuses = ["sent", "in_lab", "received", "seated", "cancelled"];
    public static bool IsStatus(string? s) => s != null && Statuses.Contains(s);
    public static bool MayTransition(string from, string to) => from switch
    {
        "sent" => to is "in_lab" or "received" or "cancelled",
        "in_lab" => to is "received" or "cancelled",
        "received" => to == "seated",
        _ => false
    };

    public static bool ValidCreate(CreateLabCase request) =>
        request.OperationId != Guid.Empty &&
        !string.IsNullOrWhiteSpace(request.LabName) && request.LabName.Trim().Length <= 160 &&
        !string.IsNullOrWhiteSpace(request.CaseType) && request.CaseType.Trim().Length <= 120 &&
        (request.ToothFdi == null || Validation.Tooth(request.ToothFdi.Value)) &&
        (request.Shade == null || request.Shade.Trim().Length <= 40) &&
        (request.Note == null || request.Note.Length <= 1000) &&
        request.FeeMru >= 0 && request.FeeMru <= 100000000 &&
        request.FeeMru == decimal.Round(request.FeeMru, 2);
}

public static class LabCases
{
    public static IEndpointRouteBuilder MapLabCases(this IEndpointRouteBuilder routes)
    {
        // No filter can widen the clinic boundary.
        routes.MapGet("/api/v1/lab-cases", async (
            ClaimsPrincipal user, DentalDb db, string? status) =>
        {
            if (status != null && !LabCaseRules.IsStatus(status))
                return Results.BadRequest(new { error = "invalid_lab_status" });
            var clinic = Security.Clinic(user);
            var query = db.LabCases.AsNoTracking().Where(x => x.TenantId==clinic.ToString("D"));
            if (status != null) query = query.Where(x => x.Status == status);
            var rows = await query.OrderBy(x => x.DueAt ?? DateTimeOffset.MaxValue)
                .ThenByDescending(x => x.CreatedAt).Take(250)
                .Select(x => new {
                    x.Id, x.PatientId, x.LabName, x.CaseType, x.ToothFdi,
                    x.Shade, x.FeeMru, x.Status, x.Version, x.DueAt, x.SentAt,
                    x.ReceivedAt, x.SeatedAt, x.CreatedAt
                }).ToListAsync();
            Security.Audit(db, user, "lab_cases.read", "lab_case", Guid.Empty);
            await db.SaveChangesAsync();
            return Results.Ok(rows);
        }).RequireAuthorization("medical");

        routes.MapGet("/api/v1/patients/{patientId:guid}/lab-cases", async (
            Guid patientId, ClaimsPrincipal user, DentalDb db) =>
        {
            var clinic = Security.Clinic(user);
            if (!await db.Patients.AnyAsync(x => x.TenantId==clinic.ToString("D") && x.Id == patientId))
                return Results.NotFound();
            var rows = await db.LabCases.AsNoTracking()
                .Where(x => x.TenantId==clinic.ToString("D") && x.PatientId == patientId)
                .OrderByDescending(x => x.CreatedAt).Take(250)
                .Select(x => new {
                    x.Id, x.PatientId, x.LabName, x.CaseType, x.ToothFdi,
                    x.Shade, x.Note, x.FeeMru, x.Status, x.Version, x.DueAt,
                    x.SentAt, x.ReceivedAt, x.SeatedAt, x.CreatedAt
                }).ToListAsync();
            Security.Audit(db, user, "lab_cases.patient_read", "patient", patientId);
            await db.SaveChangesAsync();
            return Results.Ok(rows);
        }).RequireAuthorization("medical");

        routes.MapPost("/api/v1/patients/{patientId:guid}/lab-cases", async (
            Guid patientId, CreateLabCase input, ClaimsPrincipal user, DentalDb db) =>
        {
            if (!LabCaseRules.ValidCreate(input))
                return Results.BadRequest(new { error = "invalid_lab_case" });
            var clinic = Security.Clinic(user);
            if (!await db.Patients.AnyAsync(x => x.TenantId==clinic.ToString("D") && x.Id == patientId))
                return Results.NotFound();
            var labName = input.LabName.Trim();
            var caseType = input.CaseType.Trim();
            var shade = input.Shade?.Trim();
            var old = await db.LabCases.AsNoTracking().FirstOrDefaultAsync(
                x => x.TenantId==clinic.ToString("D") && x.OperationId == input.OperationId);
            if (old != null)
            {
                if (old.PatientId != patientId || old.LabName != labName ||
                    old.CaseType != caseType || old.ToothFdi != input.ToothFdi ||
                    old.Shade != shade || old.FeeMru != input.FeeMru ||
                    old.Note != (input.Note ?? "") || old.DueAt != input.DueAt)
                    return Results.Conflict(new { error = "operation_payload_mismatch" });
                return Results.Ok(new { old.Id, old.Status, old.Version, repeated = true });
            }
            var item = new LabCase {
                ClinicId = clinic, PatientId = patientId, AuthorId = Security.Actor(user),
                OperationId = input.OperationId, LabName = labName, CaseType = caseType,
                ToothFdi = input.ToothFdi, Shade = shade, FeeMru = input.FeeMru,
                Note = input.Note ?? "", DueAt = input.DueAt
            };
            db.LabCases.Add(item);
            Security.Audit(db, user, "lab_case.created", "lab_case", item.Id);
            try { await db.SaveChangesAsync(); }
            catch (DbUpdateException e) when (
                e.InnerException is Npgsql.PostgresException pg && pg.SqlState == "23505")
            {
                return Results.Conflict(new { error = "concurrent_operation_retry" });
            }
            return Results.Created("/api/v1/patients/" + patientId + "/lab-cases",
                new { item.Id, item.Status, item.Version, repeated = false });
        }).RequireAuthorization("medical_write");

        routes.MapPut("/api/v1/lab-cases/{id:guid}/status", async (
            Guid id, UpdateLabCaseStatus input, ClaimsPrincipal user, DentalDb db) =>
        {
            if (input.Version < 1 || !LabCaseRules.IsStatus(input.Status))
                return Results.BadRequest(new { error = "invalid_lab_status" });
            var clinic = Security.Clinic(user);
            var item = await db.LabCases.FirstOrDefaultAsync(x => x.Id == id && x.TenantId==clinic.ToString("D"));
            if (item == null) return Results.NotFound();
            if (item.Version != input.Version)
                return Results.Conflict(new { error = "stale_version" });
            if (!LabCaseRules.MayTransition(item.Status, input.Status))
                return Results.Conflict(new { error = "invalid_lab_transition" });
            item.Status = input.Status;
            item.Version++;
            var now = DateTimeOffset.UtcNow;
            if (input.Status == "received") item.ReceivedAt = now;
            if (input.Status == "seated") item.SeatedAt = now;
            Security.Audit(db, user, "lab_case.status_changed", "lab_case", item.Id);
            try { await db.SaveChangesAsync(); }
            catch (DbUpdateConcurrencyException)
            {
                return Results.Conflict(new { error = "concurrent_update" });
            }
            return Results.Ok(new { item.Id, item.Status, item.Version, item.ReceivedAt, item.SeatedAt });
        }).RequireAuthorization("medical_write");

        return routes;
    }
}

public sealed record CreateLabCase(Guid OperationId, string LabName, string CaseType,
    int? ToothFdi, string? Shade, decimal FeeMru, DateTimeOffset? DueAt, string? Note);
public sealed record UpdateLabCaseStatus(string Status, int Version);
