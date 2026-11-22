using Microsoft.EntityFrameworkCore;

namespace Dental.Api;

/// <summary>
/// Additive Development-only bootstrap for treatment billing. Production must
/// apply the reviewed SQL migration through the controlled migration process.
/// </summary>
public static class ClinicalBillingSchemaBootstrap
{
    public static Task<int> EnsureDevelopmentSchemaAsync(DentalDb db) =>
        db.Database.ExecuteSqlRawAsync("""
            ALTER TABLE IF EXISTS public."TreatmentPlanItems"
                ADD COLUMN IF NOT EXISTS "InvoiceId" uuid NULL;
            ALTER TABLE IF EXISTS public."TreatmentPlanItems"
                ADD COLUMN IF NOT EXISTS "BilledAt" timestamp with time zone NULL;
            ALTER TABLE IF EXISTS public."Invoices"
                ADD COLUMN IF NOT EXISTS "CreatedAt" timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP;
            ALTER TABLE IF EXISTS public."Payments"
                ADD COLUMN IF NOT EXISTS "CreatedAt" timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP;

            CREATE UNIQUE INDEX IF NOT EXISTS "UX_Invoices_ClinicId_Id"
                ON public."Invoices" ("ClinicId", "Id");
            CREATE INDEX IF NOT EXISTS "IX_TreatmentPlanItems_ClinicId_InvoiceId"
                ON public."TreatmentPlanItems" ("ClinicId", "InvoiceId");

            DO $migration$
            BEGIN
                IF NOT EXISTS (
                    SELECT 1 FROM pg_constraint
                    WHERE conrelid = 'public."TreatmentPlanItems"'::regclass
                      AND conname = 'FK_TreatmentPlanItems_Invoices_ClinicId_InvoiceId'
                ) THEN
                    ALTER TABLE public."TreatmentPlanItems"
                        ADD CONSTRAINT "FK_TreatmentPlanItems_Invoices_ClinicId_InvoiceId"
                        FOREIGN KEY ("ClinicId", "InvoiceId")
                        REFERENCES public."Invoices" ("ClinicId", "Id")
                        ON DELETE RESTRICT NOT VALID;
                END IF;

                IF NOT EXISTS (
                    SELECT 1 FROM pg_constraint
                    WHERE conrelid = 'public."TreatmentPlanItems"'::regclass
                      AND conname = 'CK_TreatmentPlanItems_BillingState'
                ) THEN
                    ALTER TABLE public."TreatmentPlanItems"
                        ADD CONSTRAINT "CK_TreatmentPlanItems_BillingState"
                        CHECK (
                            ("InvoiceId" IS NULL AND "BilledAt" IS NULL)
                            OR
                            ("InvoiceId" IS NOT NULL AND "BilledAt" IS NOT NULL AND "Status" = 'completed')
                        ) NOT VALID;
                END IF;
            END;
            $migration$;

            ALTER TABLE public."TreatmentPlanItems"
                VALIDATE CONSTRAINT "FK_TreatmentPlanItems_Invoices_ClinicId_InvoiceId";
            ALTER TABLE public."TreatmentPlanItems"
                VALIDATE CONSTRAINT "CK_TreatmentPlanItems_BillingState";
            """);
}
