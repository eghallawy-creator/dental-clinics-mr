-- DentalERP-inspired waiting-room queue timestamps.
-- Additive only: reuses the existing RLS-protected Appointments relation.
-- Production application remains blocked until the migration baseline and RLS gate are approved.

ALTER TABLE public."Appointments"
    ADD COLUMN IF NOT EXISTS "CheckedInAt" timestamp with time zone NULL;
ALTER TABLE public."Appointments"
    ADD COLUMN IF NOT EXISTS "CheckedOutAt" timestamp with time zone NULL;

CREATE INDEX IF NOT EXISTS "IX_Appointments_ClinicId_Status_CheckedInAt"
    ON public."Appointments" ("ClinicId", "Status", "CheckedInAt");
