using System.Security.Claims;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Routing;
using Microsoft.EntityFrameworkCore;

namespace Dental.Api;

public static class AppointmentWaitlistRules
{
    private static readonly HashSet<string> ValidDays = new(StringComparer.Ordinal)
    {
        "MONDAY", "TUESDAY", "WEDNESDAY", "THURSDAY", "FRIDAY", "SATURDAY", "SUNDAY"
    };

    public static bool ValidPreferences(string[]? days, string? preferredTime) =>
        days is not null &&
        days.Length <= 7 &&
        days.All(day => ValidDays.Contains(day)) &&
        days.Distinct(StringComparer.Ordinal).Count() == days.Length &&
        preferredTime is "any" or "morning" or "afternoon" or "evening";

    public static bool Matches(
        AppointmentWaitlistEntry entry, DateTimeOffset startsAt, Guid? dentistId)
    {
        if (entry.Status is not ("active" or "notified"))
            return false;
        if (entry.DentistId.HasValue && entry.DentistId != dentistId)
            return false;

        // Mauritania uses UTC. An equivalent instant must not match a different
        // preference merely because the caller supplied a different UTC offset.
        startsAt = startsAt.ToUniversalTime();
        var day = startsAt.DayOfWeek.ToString().ToUpperInvariant();
        if (entry.PreferredDays.Length > 0 && !entry.PreferredDays.Contains(day))
            return false;

        var time = startsAt.TimeOfDay;
        return entry.PreferredTime switch
        {
            "any" => true,
            "morning" => time >= TimeSpan.FromHours(8) && time < TimeSpan.FromHours(12),
            "afternoon" => time >= TimeSpan.FromHours(12) && time < TimeSpan.FromHours(17),
            "evening" => time >= TimeSpan.FromHours(17) && time < TimeSpan.FromHours(22),
            _ => false
        };
    }

    public static bool SameCreatePayload(
        AppointmentWaitlistEntry entry, CreateWaitlistEntry input,
        string[] days, string preferredTime, string procedureName, string notes) =>
        entry.PatientId == input.PatientId &&
        entry.DentistId == input.DentistId &&
        entry.PreferredTime == preferredTime &&
        entry.ProcedureName == procedureName &&
        entry.Notes == notes &&
        entry.PreferredDays.SequenceEqual(days, StringComparer.Ordinal);
}

public static class AppointmentWaitlistEndpoints
{
    public static IEndpointRouteBuilder MapAppointmentWaitlist(this IEndpointRouteBuilder api)
    {
        api.MapGet("/waitlist", async (ClaimsPrincipal user, DentalDb db) =>
        {
            var clinic = Security.Clinic(user);
            var tenant = clinic.ToString("D");
            var rows = await db.AppointmentWaitlist.AsNoTracking()
                .Where(x => x.TenantId == tenant && x.Status != "cancelled")
                .OrderBy(x => x.CreatedAt).ThenBy(x => x.Id)
                .Take(200)
                .Select(x => new
                {
                    x.Id, x.PatientId,
                    PatientName = db.Patients.Where(p =>
                        p.TenantId == tenant && p.Id == x.PatientId)
                        .Select(p => p.Name).FirstOrDefault(),
                    x.DentistId,
                    DentistName = db.Staff.Where(s =>
                        s.TenantId == tenant && s.Id == x.DentistId)
                        .Select(s => s.Name).FirstOrDefault(),
                    x.PreferredDays, x.PreferredTime, x.ProcedureName, x.Notes,
                    x.Status, x.NotifiedAt, x.BookedAt, x.BookedAppointmentId,
                    x.Version, x.CreatedAt
                })
                .ToListAsync();
            Security.Audit(db, user, "appointment_waitlist.read", "appointment_waitlist", clinic);
            await db.SaveChangesAsync();
            return Results.Ok(rows);
        }).RequireAuthorization("booking");

        api.MapGet("/waitlist/matches", async (
            DateTimeOffset startsAt, Guid? dentistId, ClaimsPrincipal user, DentalDb db) =>
        {
            var clinic = Security.Clinic(user);
            var tenant = clinic.ToString("D");
            var candidates = await db.AppointmentWaitlist.AsNoTracking()
                .Where(x => x.TenantId == tenant && (x.Status == "active" || x.Status == "notified"))
                .OrderBy(x => x.CreatedAt)
                .Take(500)
                .ToListAsync();
            var matches = candidates.Where(x =>
                AppointmentWaitlistRules.Matches(x, startsAt, dentistId)).ToList();

            var patientIds = matches.Select(x => x.PatientId).Distinct().ToArray();
            var patientNames = await db.Patients.AsNoTracking()
                .Where(p => p.TenantId == tenant && patientIds.Contains(p.Id))
                .Select(p => new { p.Id, p.Name })
                .ToDictionaryAsync(p => p.Id, p => p.Name);

            Security.Audit(db, user, "appointment_waitlist.matches.read", "appointment_waitlist", clinic);
            await db.SaveChangesAsync();

            return Results.Ok(matches.Select(x => new
            {
                x.Id, x.PatientId,
                PatientName = patientNames.GetValueOrDefault(x.PatientId),
                x.DentistId, x.PreferredDays, x.PreferredTime,
                x.ProcedureName, x.CreatedAt, x.Version
            }));
        }).RequireAuthorization("booking");

        api.MapPost("/waitlist", async (
            CreateWaitlistEntry input, ClaimsPrincipal user, DentalDb db) =>
        {
            var clinic = Security.Clinic(user);
            var tenant = clinic.ToString("D");
            if (input.PreferredDays?.Any(day => day is null) == true)
                return Results.BadRequest(new { error = "invalid_waitlist_entry" });
            var days = (input.PreferredDays ?? []).Select(x => x.Trim().ToUpperInvariant()).ToArray();
            var preferredTime = (input.PreferredTime ?? "any").Trim().ToLowerInvariant();
            var procedureName = (input.ProcedureName ?? "").Trim();
            var notes = (input.Notes ?? "").Trim();

            if (input.OperationId == Guid.Empty || input.PatientId == Guid.Empty ||
                !AppointmentWaitlistRules.ValidPreferences(days, preferredTime) ||
                procedureName.Length > 160 || notes.Length > 500)
                return Results.BadRequest(new { error = "invalid_waitlist_entry" });

            if (!await db.Patients.AsNoTracking()
                .AnyAsync(p => p.Id == input.PatientId && p.TenantId == tenant))
                return Results.NotFound();

            if (input.DentistId.HasValue && !await db.Staff.AsNoTracking().AnyAsync(s =>
                s.Id == input.DentistId && s.TenantId == tenant && s.Role == Roles.Dentist && s.Active))
                return Results.NotFound();

            var existing = await db.AppointmentWaitlist.AsNoTracking().FirstOrDefaultAsync(x =>
                x.TenantId == tenant && x.OperationId == input.OperationId);
            if (existing is not null)
            {
                if (!AppointmentWaitlistRules.SameCreatePayload(
                    existing, input, days, preferredTime, procedureName, notes))
                    return Results.Conflict(new { error = "operation_payload_mismatch" });
                return Results.Ok(new { existing.Id, existing.Status, existing.Version, repeated = true });
            }

            var entry = new AppointmentWaitlistEntry
            {
                ClinicId = clinic,
                PatientId = input.PatientId,
                OperationId = input.OperationId,
                DentistId = input.DentistId,
                PreferredDays = days,
                PreferredTime = preferredTime,
                ProcedureName = procedureName,
                Notes = notes,
                Status = "active",
                CreatedAt = DateTimeOffset.UtcNow
            };
            db.AppointmentWaitlist.Add(entry);
            Security.Audit(db, user, "appointment_waitlist.created", "appointment_waitlist", entry.Id);
            try
            {
                await db.SaveChangesAsync();
            }
            catch (DbUpdateException)
            {
                return Results.Conflict(new { error = "concurrent_waitlist_create_retry" });
            }
            return Results.Created("/api/v1/waitlist", new
            {
                entry.Id, entry.Status, entry.Version, repeated = false
            });
        }).RequireAuthorization("booking");

        api.MapPost("/waitlist/{id:guid}/notify", async (
            Guid id, ClaimsPrincipal user, DentalDb db) =>
        {
            var clinic = Security.Clinic(user);
            var entry = await db.AppointmentWaitlist.FirstOrDefaultAsync(x =>
                x.Id == id && x.TenantId == clinic.ToString("D"));
            if (entry is null)
                return Results.NotFound();
            if (entry.Status == "notified")
                return Results.Ok(new { entry.Id, entry.Status, entry.Version, repeated = true });
            if (entry.Status != "active")
                return Results.Conflict(new { error = "waitlist_entry_not_notifiable" });

            entry.Status = "notified";
            entry.NotifiedAt = DateTimeOffset.UtcNow;
            entry.Version++;
            Security.Audit(db, user, "appointment_waitlist.notified", "appointment_waitlist", entry.Id);
            try
            {
                await db.SaveChangesAsync();
            }
            catch (DbUpdateConcurrencyException)
            {
                return Results.Conflict(new { error = "concurrent_waitlist_update" });
            }
            return Results.Ok(new { entry.Id, entry.Status, entry.NotifiedAt, entry.Version, repeated = false });
        }).RequireAuthorization("booking");

        api.MapPost("/waitlist/{id:guid}/cancel", async (
            Guid id, ClaimsPrincipal user, DentalDb db) =>
        {
            var clinic = Security.Clinic(user);
            var entry = await db.AppointmentWaitlist.FirstOrDefaultAsync(x =>
                x.Id == id && x.TenantId == clinic.ToString("D"));
            if (entry is null)
                return Results.NotFound();
            if (entry.Status == "cancelled")
                return Results.Ok(new { entry.Id, entry.Status, entry.Version, repeated = true });
            if (entry.Status == "booked")
                return Results.Conflict(new { error = "booked_waitlist_entry_cannot_cancel" });

            entry.Status = "cancelled";
            entry.Version++;
            Security.Audit(db, user, "appointment_waitlist.cancelled", "appointment_waitlist", entry.Id);
            try
            {
                await db.SaveChangesAsync();
            }
            catch (DbUpdateConcurrencyException)
            {
                return Results.Conflict(new { error = "concurrent_waitlist_update" });
            }
            return Results.Ok(new { entry.Id, entry.Status, entry.Version, repeated = false });
        }).RequireAuthorization("booking");

        api.MapPost("/waitlist/{id:guid}/book", async (
            Guid id, BookWaitlistEntry input, ClaimsPrincipal user, DentalDb db) =>
        {
            var clinic = Security.Clinic(user);
            var tenant = clinic.ToString("D");
            if (input.AppointmentId == Guid.Empty)
                return Results.BadRequest(new { error = "invalid_appointment_id" });

            var entry = await db.AppointmentWaitlist.FirstOrDefaultAsync(x =>
                x.Id == id && x.TenantId == tenant);
            if (entry is null)
                return Results.NotFound();
            if (entry.Status == "booked" && entry.BookedAppointmentId == input.AppointmentId)
                return Results.Ok(new { entry.Id, entry.Status, entry.BookedAppointmentId, entry.Version, repeated = true });
            if (entry.Status is not ("active" or "notified"))
                return Results.Conflict(new { error = "waitlist_entry_not_bookable" });
            if (entry.Version != input.Version)
                return Results.Conflict(new { error = "stale_version" });

            var appointment = await db.Appointments.AsNoTracking().FirstOrDefaultAsync(a =>
                a.Id == input.AppointmentId && a.TenantId == tenant);
            if (appointment is null)
                return Results.NotFound();
            if (appointment.PatientId != entry.PatientId || appointment.Status != "scheduled" ||
                !AppointmentWaitlistRules.Matches(entry, appointment.StartsAt, appointment.DentistId))
                return Results.Conflict(new { error = "appointment_does_not_match_waitlist_entry" });

            entry.Status = "booked";
            entry.BookedAt = DateTimeOffset.UtcNow;
            entry.BookedAppointmentId = appointment.Id;
            entry.Version++;
            Security.Audit(db, user, "appointment_waitlist.booked", "appointment_waitlist", entry.Id);
            try
            {
                await db.SaveChangesAsync();
            }
            catch (DbUpdateConcurrencyException)
            {
                return Results.Conflict(new { error = "concurrent_waitlist_update" });
            }
            return Results.Ok(new
            {
                entry.Id, entry.Status, entry.BookedAppointmentId, entry.BookedAt,
                entry.Version, repeated = false
            });
        }).RequireAuthorization("booking");

        return api;
    }
}

public sealed record CreateWaitlistEntry(
    Guid OperationId, Guid PatientId, Guid? DentistId,
    string[]? PreferredDays, string? PreferredTime, string? ProcedureName, string? Notes);

public sealed record BookWaitlistEntry(Guid AppointmentId, int Version);
