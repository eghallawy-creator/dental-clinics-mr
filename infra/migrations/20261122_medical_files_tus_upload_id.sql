-- Additive idempotency metadata for resumable tus uploads.
-- Apply after 20261122_medical_files_rls.sql as dental_migrator.
-- No existing medical-file rows are rewritten and tenant RLS policies are unchanged.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $$
BEGIN
    IF current_user <> 'dental_migrator' THEN
        RAISE EXCEPTION 'Run this migration as dental_migrator, not %', current_user;
    END IF;
    IF to_regclass('public."MedicalFiles"') IS NULL THEN
        RAISE EXCEPTION 'MedicalFiles table is missing; apply 20261122_medical_files_rls.sql first';
    END IF;
END
$$;

ALTER TABLE public."MedicalFiles"
    ADD COLUMN IF NOT EXISTS "TusUploadId" character varying(32);

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_constraint
        WHERE conrelid = 'public."MedicalFiles"'::regclass
          AND conname = 'CK_MedicalFiles_TusUploadId'
    ) THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "CK_MedicalFiles_TusUploadId"
            CHECK ("TusUploadId" IS NULL OR "TusUploadId" ~ '^[0-9a-f]{32}$')
            NOT VALID;
    END IF;
END
$$;

ALTER TABLE public."MedicalFiles"
    VALIDATE CONSTRAINT "CK_MedicalFiles_TusUploadId";

CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ClinicId_TusUploadId"
    ON public."MedicalFiles" ("ClinicId", "TusUploadId")
    WHERE "TusUploadId" IS NOT NULL;

COMMIT;
