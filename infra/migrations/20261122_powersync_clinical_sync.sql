-- Add the PowerSync operation UUIDs only after the canonical tenant-RLS
-- device migration from the security stack has been applied.
-- Run as dental_migrator. This is NOT an EF Core migration baseline.
-- Legacy operation IDs are deterministically backfilled from immutable row IDs.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '180s';

DO $preflight$
BEGIN
    IF current_user <> 'dental_migrator' THEN
        RAISE EXCEPTION 'Run this migration as dental_migrator, not %', current_user;
    END IF;

    IF to_regclass('public."TrustedDevices"') IS NULL
       OR to_regclass('public."SyncOperationReceipts"') IS NULL THEN
        RAISE EXCEPTION 'Apply 20261122_powersync_device_security.sql from the RLS stack before this migration';
    END IF;

    IF to_regprocedure('public.dental_current_clinic_id()') IS NULL THEN
        RAISE EXCEPTION 'The signed tenant-context helper is missing; apply the core RLS migration first';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_roles
        WHERE rolname = 'dental_auth_definer'
          AND rolbypassrls
          AND NOT rolcanlogin
          AND NOT rolinherit
    ) OR NOT pg_has_role(current_user, 'dental_auth_definer', 'SET') THEN
        RAISE EXCEPTION 'The restricted NOLOGIN dental_auth_definer BYPASSRLS role and SET-only migrator membership are required';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_class c
        JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public'
          AND c.relname = 'TrustedDevices'
          AND c.relrowsecurity
          AND c.relforcerowsecurity
    ) OR NOT EXISTS (
        SELECT 1 FROM pg_class c
        JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public'
          AND c.relname = 'SyncOperationReceipts'
          AND c.relrowsecurity
          AND c.relforcerowsecurity
    ) THEN
        RAISE EXCEPTION 'TrustedDevices and SyncOperationReceipts must already have ENABLE and FORCE ROW LEVEL SECURITY';
    END IF;

    IF (
        SELECT count(*)
        FROM pg_policies
        WHERE schemaname = 'public'
          AND tablename IN ('TrustedDevices', 'SyncOperationReceipts')
          AND policyname IN ('clinic_isolation', 'clinic_isolation_floor')
    ) <> 4 THEN
        RAISE EXCEPTION 'Trusted-device and sync-receipt tenant isolation policies are missing';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_class c
        JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public'
          AND c.relname = 'Visits'
          AND c.relrowsecurity
          AND c.relforcerowsecurity
    ) OR NOT EXISTS (
        SELECT 1 FROM pg_class c
        JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public'
          AND c.relname = 'Patients'
          AND c.relrowsecurity
          AND c.relforcerowsecurity
    ) OR NOT EXISTS (
        SELECT 1 FROM pg_class c
        JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public'
          AND c.relname = 'Staff'
          AND c.relrowsecurity
          AND c.relforcerowsecurity
    ) THEN
        RAISE EXCEPTION 'Visits, Patients and Staff must already have ENABLE and FORCE ROW LEVEL SECURITY';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='Visits' AND column_name='ClinicId')
       OR NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='Visits' AND column_name='Id')
       OR NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='Visits' AND column_name='PatientId')
       OR NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='Visits' AND column_name='DentistId')
       OR NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='Patients' AND column_name='ClinicId')
       OR NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='Patients' AND column_name='Id')
       OR NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='Staff' AND column_name='ClinicId')
       OR NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='Staff' AND column_name='Id') THEN
        RAISE EXCEPTION 'The existing Visits/Patients/Staff schema is incomplete; no PowerSync migration changes were applied';
    END IF;
END
$preflight$;

-- These tables and their RLS policies are owned by the predecessor security
-- migration. Do not create fallback tables here: that would silently create
-- tenant-sensitive tables without FORCE RLS.
LOCK TABLE public."SyncOperationReceipts", public."Visits" IN ACCESS EXCLUSIVE MODE;

ALTER TABLE public."SyncOperationReceipts"
    ADD COLUMN IF NOT EXISTS "OperationId" uuid;
ALTER TABLE public."Visits"
    ADD COLUMN IF NOT EXISTS "OperationId" uuid;

-- FORCE RLS also applies to the migration owner. Use a one-transaction,
-- no-argument SECURITY DEFINER helper owned by the existing restricted
-- BYPASSRLS role. It has only temporary column-level SELECT/UPDATE rights,
-- is dropped before COMMIT, and no runtime role receives these privileges.
GRANT SELECT ("Id", "OperationId"), UPDATE ("OperationId")
    ON TABLE public."SyncOperationReceipts", public."Visits"
    TO dental_auth_definer;
GRANT CREATE ON SCHEMA public TO dental_auth_definer;

CREATE FUNCTION public.dental_backfill_powersync_operation_ids_20261122()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $backfill$
BEGIN
    -- Legacy receipts have no envelope UUID. Their immutable receipt row ID
    -- becomes the stable legacy key; new receipts use the client operation UUID.
    UPDATE public."SyncOperationReceipts"
       SET "OperationId" = "Id"
     WHERE "OperationId" IS NULL;

    -- Legacy visits likewise use their immutable entity ID. Re-running this
    -- migration cannot generate a different ID or duplicate a mutation.
    UPDATE public."Visits"
       SET "OperationId" = "Id"
     WHERE "OperationId" IS NULL;
END
$backfill$;

REVOKE ALL ON FUNCTION public.dental_backfill_powersync_operation_ids_20261122() FROM PUBLIC;
ALTER FUNCTION public.dental_backfill_powersync_operation_ids_20261122()
    OWNER TO dental_auth_definer;

SET LOCAL ROLE dental_auth_definer;
SELECT public.dental_backfill_powersync_operation_ids_20261122();
DROP FUNCTION public.dental_backfill_powersync_operation_ids_20261122();
RESET ROLE;

REVOKE CREATE ON SCHEMA public FROM dental_auth_definer;
REVOKE SELECT ("Id", "OperationId"), UPDATE ("OperationId")
    ON TABLE public."SyncOperationReceipts", public."Visits"
    FROM dental_auth_definer;

ALTER TABLE public."SyncOperationReceipts"
    ALTER COLUMN "OperationId" SET NOT NULL;
ALTER TABLE public."Visits"
    ALTER COLUMN "OperationId" SET NOT NULL;

DO $constraints$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conrelid = 'public."SyncOperationReceipts"'::regclass
          AND conname = 'CK_SyncOperationReceipts_OperationId_NotEmpty'
    ) THEN
        ALTER TABLE public."SyncOperationReceipts"
            ADD CONSTRAINT "CK_SyncOperationReceipts_OperationId_NotEmpty"
            CHECK ("OperationId" <> '00000000-0000-0000-0000-000000000000'::uuid) NOT VALID;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conrelid = 'public."Visits"'::regclass
          AND conname = 'CK_Visits_OperationId_NotEmpty'
    ) THEN
        ALTER TABLE public."Visits"
            ADD CONSTRAINT "CK_Visits_OperationId_NotEmpty"
            CHECK ("OperationId" <> '00000000-0000-0000-0000-000000000000'::uuid) NOT VALID;
    END IF;
END
$constraints$;

ALTER TABLE public."SyncOperationReceipts"
    VALIDATE CONSTRAINT "CK_SyncOperationReceipts_OperationId_NotEmpty";
ALTER TABLE public."Visits"
    VALIDATE CONSTRAINT "CK_Visits_OperationId_NotEmpty";

DO $duplicate_guard$
BEGIN
    IF EXISTS (
        SELECT 1 FROM public."SyncOperationReceipts"
        GROUP BY "ClinicId", "OperationId"
        HAVING count(*) > 1
    ) THEN
        RAISE EXCEPTION 'Duplicate clinic operation receipts require manual reconciliation before PowerSync migration';
    END IF;

    IF EXISTS (
        SELECT 1 FROM public."Visits"
        GROUP BY "ClinicId", "OperationId"
        HAVING count(*) > 1
    ) THEN
        RAISE EXCEPTION 'Duplicate clinic visit operation IDs require manual reconciliation before PowerSync migration';
    END IF;
END
$duplicate_guard$;

CREATE UNIQUE INDEX IF NOT EXISTS "UX_SyncOperationReceipts_Clinic_Device_Client_Operation"
    ON public."SyncOperationReceipts" ("ClinicId", "DeviceId", "ClientId", "ClientOperationId");
DROP INDEX IF EXISTS public."UX_SyncOperationReceipts_Clinic_Device_Operation";
CREATE UNIQUE INDEX IF NOT EXISTS "UX_SyncOperationReceipts_Clinic_Operation"
    ON public."SyncOperationReceipts" ("ClinicId", "OperationId");

CREATE UNIQUE INDEX IF NOT EXISTS "UX_Patients_ClinicId_Id"
    ON public."Patients" ("ClinicId", "Id");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_Staff_ClinicId_Id"
    ON public."Staff" ("ClinicId", "Id");

DO $visit_foreign_keys$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conrelid = 'public."Visits"'::regclass
          AND conname = 'FK_Visits_Patients_ClinicId_PatientId'
    ) THEN
        ALTER TABLE public."Visits"
            ADD CONSTRAINT "FK_Visits_Patients_ClinicId_PatientId"
            FOREIGN KEY ("ClinicId", "PatientId")
            REFERENCES public."Patients" ("ClinicId", "Id") NOT VALID;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conrelid = 'public."Visits"'::regclass
          AND conname = 'FK_Visits_Staff_ClinicId_DentistId'
    ) THEN
        ALTER TABLE public."Visits"
            ADD CONSTRAINT "FK_Visits_Staff_ClinicId_DentistId"
            FOREIGN KEY ("ClinicId", "DentistId")
            REFERENCES public."Staff" ("ClinicId", "Id") NOT VALID;
    END IF;
END
$visit_foreign_keys$;

ALTER TABLE public."Visits"
    VALIDATE CONSTRAINT "FK_Visits_Patients_ClinicId_PatientId";
ALTER TABLE public."Visits"
    VALIDATE CONSTRAINT "FK_Visits_Staff_ClinicId_DentistId";

CREATE UNIQUE INDEX IF NOT EXISTS "UX_Visits_Clinic_Operation"
    ON public."Visits" ("ClinicId", "OperationId");

COMMIT;
