using System.Security.Claims;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Routing;
using Microsoft.EntityFrameworkCore;

namespace Dental.Api;

// Original .NET implementation of the patient-arrival workflow reviewed in
// DentalERP (MIT). No Next.js/Prisma runtime or third-party code is imported.
public static class AppointmentWorkflowRules
{
    public const string Scheduled = "scheduled";
    public const string CheckedIn = "checked_in";
    public const string Completed = "completed";
    public const string Cancelled = "cancelled";

    public static bool CanCheckIn(string status) => status == Scheduled;
    public static bool CanComplete(string status) => status == CheckedIn;
    public static bool CanCancel(string status) => status == Scheduled;
}

public static class AppointmentWorkflowEndpoints
{
    public static IEndpointRouteBuilder MapAppointmentWorkflow(this IEndpointRouteBuilder routes)
    {
        // Reception/booking staff register the patient's arrival, never clinical notes.
        routes.MapPost("/api/v1/appointments/{id:guid}/check-in",
            (Guid id, ClaimsPrincipal user, DentalDb db) =>
                AdvanceAsync(id, user, db, AppointmentWorkflowRules.Scheduled,
                    AppointmentWorkflowRules.CheckedIn, "appointment.checked_in"))
            .RequireAuthorization("booking");

        // A clinician closes the operational appointment only after check-in.
        // The clinical visit is still created separately via POST /api/v1/visits.
        routes.MapPost("/api/v1/appointments/{id:guid}/check-out",
            (Guid id, ClaimsPrincipal user, DentalDb db) =>
                AdvanceAsync(id, user, db, AppointmentWorkflowRules.CheckedIn,
                    AppointmentWorkflowRules.Completed, "appointment.completed"))
            .RequireAuthorization("medical_write");

        // Live operational queue. It exposes patient identity and arrival time only,
        // never clinical notes, diagnoses, alerts or imaging.
        routes.MapGet("/api/v1/appointments/queue", async (
            ClaimsPrincipal user, DentalDb db) =>
        {
            var clinic = Security.Clinic(user);
            var tenant = clinic.ToString("D");
            var now = DateTimeOffset.UtcNow;
            var rows = await db.Appointments.AsNoTracking()
                .Where(a => a.TenantId == tenant && a.Status == AppointmentWorkflowRules.CheckedIn)
                .OrderBy(a => a.CheckedInAt ?? a.StartsAt).ThenBy(a => a.Id)
                .Take(100)
                .Select(a => new
                {
                    a.Id,
                    a.PatientId,
                    PatientName = db.Patients.Where(p =>
                        p.TenantId == tenant && p.Id == a.PatientId)
                        .Select(p => p.Name).FirstOrDefault(),
                    a.StartsAt,
                    a.CheckedInAt,
                    a.DentistId,
                    DentistName = db.Staff.Where(s =>
                        s.TenantId == tenant && s.Id == a.DentistId)
                        .Select(s => s.Name).FirstOrDefault(),
                    a.ChairId,
                    ChairName = db.DentalChairs.Where(ch =>
                        ch.TenantId == tenant && ch.Id == a.ChairId)
                        .Select(ch => ch.Name).FirstOrDefault()
                })
                .ToListAsync();

            Security.Audit(db, user, "appointment_queue.read", "appointment_queue", clinic);
            await db.SaveChangesAsync();

            return Results.Ok(rows.Select(row => new
            {
                row.Id,
                row.PatientId,
                row.PatientName,
                row.StartsAt,
                row.CheckedInAt,
                row.DentistId,
                row.DentistName,
                row.ChairId,
                row.ChairName,
                WaitMinutes = row.CheckedInAt.HasValue
                    ? (int?)Math.Max(0, (int)(now - row.CheckedInAt.Value).TotalMinutes)
                    : null
            }));
        }).RequireAuthorization("booking");

        return routes;
    }

    private static async Task<IResult> AdvanceAsync(
        Guid id, ClaimsPrincipal user, DentalDb db,
        string requiredStatus, string nextStatus, string auditAction)
    {
        var clinic = Security.Clinic(user);
        var appointment = await db.Appointments.FirstOrDefaultAsync(a =>
            a.Id == id && a.TenantId == clinic.ToString("D"));
        if (appointment is null)
            return Results.NotFound();

        // Safe retry after a lost response: no new write or audit event.
        if (appointment.Status == nextStatus)
            return Results.Ok(new
            {
                appointment.Id, appointment.Status, appointment.Version,
                appointment.CheckedInAt, appointment.CheckedOutAt, repeated = true
            });

        if (appointment.Status != requiredStatus)
            return Results.Conflict(new
            {
                error = "invalid_appointment_transition",
                currentStatus = appointment.Status,
                requiredStatus
            });

        var now = DateTimeOffset.UtcNow;
        appointment.Status = nextStatus;
        if (nextStatus == AppointmentWorkflowRules.CheckedIn)
            appointment.CheckedInAt = now;
        if (nextStatus == AppointmentWorkflowRules.Completed)
            appointment.CheckedOutAt = now;
        appointment.Version++;
        Security.Audit(db, user, auditAction, "appointment", appointment.Id);
        try
        {
            await db.SaveChangesAsync();
        }
        catch (DbUpdateConcurrencyException)
        {
            return Results.Conflict(new { error = "concurrent_appointment_update" });
        }

        return Results.Ok(new
        {
            appointment.Id, appointment.Status, appointment.Version,
            appointment.CheckedInAt, appointment.CheckedOutAt, repeated = false
        });
    }
}
