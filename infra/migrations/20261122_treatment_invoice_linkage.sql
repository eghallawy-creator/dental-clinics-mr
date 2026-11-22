-- DentalERP-inspired treatment-to-invoice linkage and payment receipt timestamp.
-- Additive only. Apply after the existing application schema baseline.
-- No new tenant-owned table is created; the existing RLS-protected tables are reused.
-- Production application remains blocked until the migration baseline and RLS gate are approved.

ALTER TABLE public."TreatmentPlanItems"
    ADD COLUMN IF NOT EXISTS "InvoiceId" uuid NULL;
ALTER TABLE public."TreatmentPlanItems"
    ADD COLUMN IF NOT EXISTS "BilledAt" timestamp with time zone NULL;

ALTER TABLE public."Invoices"
    ADD COLUMN IF NOT EXISTS "CreatedAt" timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP;

ALTER TABLE public."Payments"
    ADD COLUMN IF NOT EXISTS "CreatedAt" timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP;

-- The composite FK prevents a treatment item in clinic A from pointing at an
-- invoice owned by clinic B, even if an application bug omits tenant filtering.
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
