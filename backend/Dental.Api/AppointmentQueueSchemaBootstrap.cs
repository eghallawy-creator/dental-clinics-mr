using Microsoft.EntityFrameworkCore;

namespace Dental.Api;

/// <summary>
/// Development-only additive schema bootstrap for patient arrival timestamps
/// and the live waiting-room queue. Production uses the reviewed SQL migration.
/// </summary>
public static class AppointmentQueueSchemaBootstrap
{
    public static Task<int> EnsureDevelopmentSchemaAsync(DentalDb db) =>
        db.Database.ExecuteSqlRawAsync("""
            ALTER TABLE IF EXISTS public."Appointments"
                ADD COLUMN IF NOT EXISTS "CheckedInAt" timestamp with time zone NULL;
            ALTER TABLE IF EXISTS public."Appointments"
                ADD COLUMN IF NOT EXISTS "CheckedOutAt" timestamp with time zone NULL;
            CREATE INDEX IF NOT EXISTS "IX_Appointments_ClinicId_Status_CheckedInAt"
                ON public."Appointments" ("ClinicId", "Status", "CheckedInAt");
            """);
}
