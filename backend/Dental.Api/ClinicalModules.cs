using System.Security.Claims;
using Microsoft.EntityFrameworkCore;

namespace Dental.Api;

// These APIs are NOT a cross-clinic HIE. Each read/write is scoped to a signed clinic identity.
// Append-only tooth findings retain historical observations; the UI selects the latest by tooth/surface.
public static class ClinicalModules
{
    public static readonly string[] Conditions =
        ["healthy","caries","restoration","crown","endo","implant","missing","fracture","watch"];
    public static readonly string[] Surfaces = ["all","mesial","distal","occlusal","buccal","lingual","incisal"];
    public static readonly string[] Statuses = ["planned","accepted","in_progress","completed","cancelled"];

    public static bool ValidFinding(int tooth, string condition, string surface, string? note) =>
        Validation.Tooth(tooth) && Conditions.Contains(condition) &&
        Surfaces.Contains(surface) && (note?.Length ?? 0) <= 1000;

    public static IEndpointRouteBuilder MapClinicalModules(this IEndpointRouteBuilder api)
    {
        api.MapGet("/api/v1/patients/{patientId:guid}/tooth-findings", async (
            Guid patientId, ClaimsPrincipal user, DentalDb db) =>
        {
            var clinic = Security.Clinic(user);
            if (!await db.Patients.AnyAsync(p => p.TenantId==clinic.ToString("D") && p.Id==patientId))
                return Results.NotFound();
            var findings = await db.ToothFindings.AsNoTracking()
                .Where(x => x.TenantId==clinic.ToString("D") && x.PatientId==patientId)
                .OrderByDescending(x => x.RecordedAt).ThenByDescending(x=>x.Id)
                .Take(500)
                .Select(x => new {x.Id,x.ToothFdi,x.Surface,x.Condition,x.Note,x.RecordedAt})
                .ToListAsync();
            Security.Audit(db,user,"tooth_findings.read","patient",patientId);
            await db.SaveChangesAsync();
            return Results.Ok(findings);
        }).RequireAuthorization("medical");

        api.MapPost("/api/v1/patients/{patientId:guid}/tooth-findings", async (
            Guid patientId, CreateToothFinding input, ClaimsPrincipal user, DentalDb db) =>
        {
            var clinic = Security.Clinic(user);
            if (input.OperationId==Guid.Empty || !ValidFinding(
                input.ToothFdi,input.Condition,input.Surface,input.Note))
                return Results.BadRequest(new {error="invalid_tooth_finding"});
            if (!await db.Patients.AnyAsync(p=>p.Id==patientId && p.TenantId==clinic.ToString("D")))
                return Results.NotFound();
            var old = await db.ToothFindings.AsNoTracking().FirstOrDefaultAsync(
                x=>x.TenantId==clinic.ToString("D") && x.OperationId==input.OperationId);
            if (old != null)
            {
                // An operation UUID is tied to an immutable clinical finding payload.
                // A retry must never silently acknowledge different diagnoses or notes.
                if (old.PatientId!=patientId || old.ToothFdi!=input.ToothFdi ||
                    old.Condition!=input.Condition || old.Surface!=input.Surface ||
                    old.Note!=(input.Note?.Trim()??""))
                    return Results.Conflict(new{error="operation_payload_mismatch"});
                return Results.Ok(new{old.Id,repeated=true});
            }
            var item = new ToothFinding {
                ClinicId=clinic,PatientId=patientId,AuthorId=Security.Actor(user),
                OperationId=input.OperationId,ToothFdi=input.ToothFdi,
                Surface=input.Surface,Condition=input.Condition,Note=input.Note?.Trim()??""
            };
            db.ToothFindings.Add(item);
            Security.Audit(db,user,"tooth_finding.created","tooth_finding",item.Id);
            await db.SaveChangesAsync();
            return Results.Created("/api/v1/patients/"+patientId+"/tooth-findings",
                new{item.Id,repeated=false});
        }).RequireAuthorization("medical_write");

        api.MapGet("/api/v1/patients/{patientId:guid}/treatment-plan", async (
            Guid patientId, ClaimsPrincipal user, DentalDb db) =>
        {
            var clinic=Security.Clinic(user);
            if (!await db.Patients.AnyAsync(p=>p.Id==patientId&&p.TenantId==clinic.ToString("D")))
                return Results.NotFound();
            var items=await db.TreatmentPlanItems.AsNoTracking()
                .Where(x=>x.TenantId==clinic.ToString("D")&&x.PatientId==patientId)
                .OrderBy(x=>x.CreatedAt).Take(200)
                .Select(x=>new{x.Id,x.ToothFdi,x.ProcedureName,x.FeeMru,x.Status,x.Version,x.InvoiceId,x.BilledAt,x.CreatedAt})
                .ToListAsync();
            Security.Audit(db,user,"treatment_plan.read","patient",patientId);
            await db.SaveChangesAsync();
            return Results.Ok(items);
        }).RequireAuthorization("medical");

        api.MapPost("/api/v1/patients/{patientId:guid}/treatment-plan", async (
            Guid patientId, CreateTreatmentPlanItem input, ClaimsPrincipal user, DentalDb db) =>
        {
            var clinic=Security.Clinic(user);
            if (input.OperationId==Guid.Empty||
                string.IsNullOrWhiteSpace(input.ProcedureName)||
                input.ProcedureName.Length>240||
                input.FeeMru<0||input.FeeMru>100000000||
                input.FeeMru!=decimal.Round(input.FeeMru,2)||
                (input.ToothFdi.HasValue&&!Validation.Tooth(input.ToothFdi.Value)))
                return Results.BadRequest(new{error="invalid_treatment_plan"});
            if (!await db.Patients.AnyAsync(p=>p.Id==patientId&&p.TenantId==clinic.ToString("D")))
                return Results.NotFound();
            var old=await db.TreatmentPlanItems.AsNoTracking().FirstOrDefaultAsync(
                x=>x.TenantId==clinic.ToString("D")&&x.OperationId==input.OperationId);
            if(old!=null)
            {
                // Compare the original creation payload, not mutable plan status/version.
                if(old.PatientId!=patientId || old.ToothFdi!=input.ToothFdi ||
                    old.ProcedureName!=input.ProcedureName.Trim() || old.FeeMru!=input.FeeMru)
                    return Results.Conflict(new{error="operation_payload_mismatch"});
                return Results.Ok(new{old.Id,repeated=true});
            }
            var item=new TreatmentPlanItem {
                ClinicId=clinic,PatientId=patientId,AuthorId=Security.Actor(user),
                OperationId=input.OperationId,ToothFdi=input.ToothFdi,
                ProcedureName=input.ProcedureName.Trim(),FeeMru=input.FeeMru
            };
            db.TreatmentPlanItems.Add(item);
            Security.Audit(db,user,"treatment_plan.created","treatment_plan",item.Id);
            await db.SaveChangesAsync();
            return Results.Created("/api/v1/patients/"+patientId+"/treatment-plan",
                new{item.Id,item.Status,item.Version,repeated=false});
        }).RequireAuthorization("medical_write");

        api.MapPut("/api/v1/treatment-plan/{id:guid}/status", async (
            Guid id, UpdateTreatmentStatus input, ClaimsPrincipal user, DentalDb db) =>
        {
            var clinic=Security.Clinic(user);
            if (input.Version<1 || !Statuses.Contains(input.Status))
                return Results.BadRequest(new{error="invalid_treatment_status"});
            var item=await db.TreatmentPlanItems
                .FirstOrDefaultAsync(x=>x.Id==id&&x.TenantId==clinic.ToString("D"));
            if(item==null)return Results.NotFound();
            if(item.InvoiceId is not null || item.BilledAt is not null)
                return Results.Conflict(new{error="billed_treatment_is_locked"});
            if(item.Version!=input.Version)return Results.Conflict(new{error="stale_version"});
            item.Status=input.Status;item.Version++;item.UpdatedAt=DateTimeOffset.UtcNow;
            Security.Audit(db,user,"treatment_plan.updated","treatment_plan",item.Id);
            try{await db.SaveChangesAsync();}
            catch(DbUpdateConcurrencyException){return Results.Conflict(new{error="concurrent_update"});}
            return Results.Ok(new{item.Id,item.Status,item.Version});
        }).RequireAuthorization("medical_write");

        return api;
    }
}

public sealed record CreateToothFinding(Guid OperationId,int ToothFdi,
    string Condition,string Surface,string? Note);
public sealed record CreateTreatmentPlanItem(Guid OperationId,int? ToothFdi,
    string ProcedureName,decimal FeeMru);
public sealed record UpdateTreatmentStatus(string Status,int Version);
