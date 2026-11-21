using System.Security.Claims;
using Microsoft.EntityFrameworkCore;

namespace Dental.Api;

// Tenant-private medical alerts (allergies, conditions, medicines, clinical risks).
// All operations MUST check patient.TenantId == signed JWT tenant; never accept a clinic ID in JSON.
public static class MedicalAlertEndpoints
{
    public static readonly string[] Categories = ["allergy","condition","medication","dental_risk"];
    public static readonly string[] Severities = ["unknown","mild","moderate","severe"];
    public static readonly string[] Statuses = ["active","resolved"];

    public static bool Validate(CreateMedicalAlert input) =>
        input.OperationId != Guid.Empty &&
        Categories.Contains(input.Category) &&
        Severities.Contains(input.Severity) &&
        !string.IsNullOrWhiteSpace(input.Name) &&
        input.Name.Length <= 200 &&
        (input.Details?.Length ?? 0) <= 1200;

    public static IEndpointRouteBuilder MapMedicalAlerts(this IEndpointRouteBuilder routes)
    {
        routes.MapGet("/api/v1/patients/{patientId:guid}/medical-alerts", async (
            Guid patientId, ClaimsPrincipal user, DentalDb db) =>
        {
            var clinicId = Security.Clinic(user);
            if (!await db.Patients.AnyAsync(p=>p.TenantId==clinicId.ToString("D") && p.Id==patientId))
                return Results.NotFound();
            var result=await db.MedicalAlerts.AsNoTracking()
                .Where(a=>a.TenantId==clinicId.ToString("D") && a.PatientId==patientId)
                .OrderByDescending(a=>a.Status=="active")
                .ThenByDescending(a=>a.RecordedAt)
                .Take(100)
                .Select(a=>new{a.Id,a.Category,a.Name,a.Details,a.Severity,a.Status,a.Version,a.RecordedAt,a.ResolvedAt})
                .ToListAsync();
            Security.Audit(db,user,"medical_alerts.read","patient",patientId);
            await db.SaveChangesAsync();
            return Results.Ok(result);
        }).RequireAuthorization("medical");

        routes.MapPost("/api/v1/patients/{patientId:guid}/medical-alerts", async (
            Guid patientId, CreateMedicalAlert input, ClaimsPrincipal user, DentalDb db) =>
        {
            var clinicId=Security.Clinic(user);
            if(!Validate(input))return Results.BadRequest(new{error="invalid_alert"});
            if(!await db.Patients.AnyAsync(p=>p.TenantId==clinicId.ToString("D")&&p.Id==patientId))
                return Results.NotFound();
            var old=await db.MedicalAlerts.AsNoTracking().FirstOrDefaultAsync(a=>
                a.TenantId==clinicId.ToString("D") && a.OperationId==input.OperationId);
            if(old != null)
            {
                // Reusing the operation UUID with a different allergy, medicine or
                // severity must not be acknowledged as a successful retry.
                if(old.PatientId!=patientId || old.Category!=input.Category ||
                    old.Name!=input.Name.Trim() || old.Details!=input.Details?.Trim() ||
                    old.Severity!=input.Severity)
                    return Results.Conflict(new{error="operation_payload_mismatch"});
                return Results.Ok(new{old.Id,repeated=true});
            }
            var alert=new MedicalAlert {
                ClinicId=clinicId,PatientId=patientId,AuthorId=Security.Actor(user),
                OperationId=input.OperationId,Category=input.Category,Name=input.Name.Trim(),
                Details=input.Details?.Trim(),Severity=input.Severity
            };
            db.MedicalAlerts.Add(alert);
            Security.Audit(db,user,"medical_alert.created","medical_alert",alert.Id);
            await db.SaveChangesAsync();
            return Results.Created("/api/v1/patients/"+patientId+"/medical-alerts",
                new{alert.Id,alert.Status,alert.Version,repeated=false});
        }).RequireAuthorization("medical_write");

        routes.MapPut("/api/v1/medical-alerts/{id:guid}/status", async (
            Guid id, UpdateMedicalAlertStatus input, ClaimsPrincipal user, DentalDb db) =>
        {
            if(!Statuses.Contains(input.Status)||input.Version<1)
                return Results.BadRequest(new{error="invalid_status"});
            var clinicId=Security.Clinic(user);
            var alert=await db.MedicalAlerts.FirstOrDefaultAsync(a=>a.Id==id&&a.TenantId==clinicId.ToString("D"));
            if(alert==null)return Results.NotFound();
            if(alert.Version!=input.Version)return Results.Conflict(new{error="stale_version"});
            alert.Status=input.Status;
            alert.Version++;
            alert.ResolvedAt=input.Status=="resolved" ? DateTimeOffset.UtcNow : null;
            Security.Audit(db,user,"medical_alert.status_changed","medical_alert",alert.Id);
            try{await db.SaveChangesAsync();}
            catch(DbUpdateConcurrencyException){return Results.Conflict(new{error="concurrent_update"});}
            return Results.Ok(new{alert.Id,alert.Status,alert.Version});
        }).RequireAuthorization("medical_write");

        return routes;
    }
}

public sealed record CreateMedicalAlert(Guid OperationId,string Category,string Name,
    string? Details,string Severity);
public sealed record UpdateMedicalAlertStatus(string Status,int Version);
