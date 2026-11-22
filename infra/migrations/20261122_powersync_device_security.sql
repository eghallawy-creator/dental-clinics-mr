-- Device registry and idempotency receipt isolation for the clinical sync foundation.
-- Apply after 20261121_postgres_rls_tenant_isolation.sql as dental_migrator.
-- Device proof secrets are stored only as AES-256-GCM ciphertext; no plaintext key column exists.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '180s';

DO $$
BEGIN
    IF current_user <> 'dental_migrator' THEN
        RAISE EXCEPTION 'Run this migration as dental_migrator, not %', current_user;
    END IF;
END
$$;

CREATE TABLE IF NOT EXISTS public."TrustedDevices" (
    "Id" uuid NOT NULL,
    "ClinicId" uuid NOT NULL,
    "UserId" uuid NOT NULL,
    "DeviceId" uuid NOT NULL,
    "DeviceName" character varying(100) NOT NULL,
    "SecretKeyVersion" character varying(16) NOT NULL,
    "SecretNonce" bytea NOT NULL,
    "SecretCiphertext" bytea NOT NULL,
    "SecretTag" bytea NOT NULL,
    "Active" boolean NOT NULL,
    "Version" integer NOT NULL,
    "LastLeaseIssuedAtUnixSeconds" bigint NOT NULL,
    "CreatedAt" timestamp with time zone NOT NULL,
    "LastSeenAt" timestamp with time zone NOT NULL,
    "RevokedAt" timestamp with time zone NULL,
    CONSTRAINT "PK_TrustedDevices" PRIMARY KEY ("Id")
);

CREATE TABLE IF NOT EXISTS public."SyncOperationReceipts" (
    "Id" uuid NOT NULL,
    "ClinicId" uuid NOT NULL,
    "DeviceId" uuid NOT NULL,
    "ClientId" uuid NOT NULL,
    "ClientOperationId" integer NOT NULL,
    "PayloadSha256" character varying(64) NOT NULL,
    "CreatedAt" timestamp with time zone NOT NULL,
    CONSTRAINT "PK_SyncOperationReceipts" PRIMARY KEY ("Id")
);

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."TrustedDevices"'::regclass AND conname = 'CK_TrustedDevices_DeviceId') THEN
        ALTER TABLE public."TrustedDevices" ADD CONSTRAINT "CK_TrustedDevices_DeviceId"
            CHECK ("DeviceId" <> '00000000-0000-0000-0000-000000000000'::uuid) NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."TrustedDevices"'::regclass AND conname = 'CK_TrustedDevices_DeviceName') THEN
        ALTER TABLE public."TrustedDevices" ADD CONSTRAINT "CK_TrustedDevices_DeviceName"
            CHECK (char_length(btrim("DeviceName")) BETWEEN 1 AND 100) NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."TrustedDevices"'::regclass AND conname = 'CK_TrustedDevices_SecretKeyVersion') THEN
        ALTER TABLE public."TrustedDevices" ADD CONSTRAINT "CK_TrustedDevices_SecretKeyVersion"
            CHECK (char_length("SecretKeyVersion") BETWEEN 2 AND 16
                   AND left("SecretKeyVersion", 1) = 'v'
                   AND substring("SecretKeyVersion" from 2) ~ '^[1-9][0-9]{0,14}'
                   AND regexp_replace(substring("SecretKeyVersion" from 2), '[0-9]', '', 'g') = '') NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."TrustedDevices"'::regclass AND conname = 'CK_TrustedDevices_SecretEnvelope') THEN
        ALTER TABLE public."TrustedDevices" ADD CONSTRAINT "CK_TrustedDevices_SecretEnvelope"
            CHECK (octet_length("SecretNonce") = 12
               AND octet_length("SecretCiphertext") = 32
               AND octet_length("SecretTag") = 16) NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."TrustedDevices"'::regclass AND conname = 'CK_TrustedDevices_Version') THEN
        ALTER TABLE public."TrustedDevices" ADD CONSTRAINT "CK_TrustedDevices_Version"
            CHECK ("Version" >= 1 AND "LastLeaseIssuedAtUnixSeconds" >= 0) NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."TrustedDevices"'::regclass AND conname = 'CK_TrustedDevices_ActiveRevocation') THEN
        ALTER TABLE public."TrustedDevices" ADD CONSTRAINT "CK_TrustedDevices_ActiveRevocation"
            CHECK (("Active" AND "RevokedAt" IS NULL) OR (NOT "Active" AND "RevokedAt" IS NOT NULL)) NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."SyncOperationReceipts"'::regclass AND conname = 'CK_SyncOperationReceipts_OperationId') THEN
        ALTER TABLE public."SyncOperationReceipts" ADD CONSTRAINT "CK_SyncOperationReceipts_OperationId"
            CHECK ("ClientOperationId" > 0) NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."SyncOperationReceipts"'::regclass AND conname = 'CK_SyncOperationReceipts_PayloadSha256') THEN
        ALTER TABLE public."SyncOperationReceipts" ADD CONSTRAINT "CK_SyncOperationReceipts_PayloadSha256"
            CHECK (char_length("PayloadSha256") = 64
                   AND regexp_replace("PayloadSha256", '[0-9A-F]', '', 'g') = '') NOT VALID;
    END IF;
END
$$;

ALTER TABLE public."TrustedDevices" VALIDATE CONSTRAINT "CK_TrustedDevices_DeviceId";
ALTER TABLE public."TrustedDevices" VALIDATE CONSTRAINT "CK_TrustedDevices_DeviceName";
ALTER TABLE public."TrustedDevices" VALIDATE CONSTRAINT "CK_TrustedDevices_SecretKeyVersion";
ALTER TABLE public."TrustedDevices" VALIDATE CONSTRAINT "CK_TrustedDevices_SecretEnvelope";
ALTER TABLE public."TrustedDevices" VALIDATE CONSTRAINT "CK_TrustedDevices_Version";
ALTER TABLE public."TrustedDevices" VALIDATE CONSTRAINT "CK_TrustedDevices_ActiveRevocation";
ALTER TABLE public."SyncOperationReceipts" VALIDATE CONSTRAINT "CK_SyncOperationReceipts_OperationId";
ALTER TABLE public."SyncOperationReceipts" VALIDATE CONSTRAINT "CK_SyncOperationReceipts_PayloadSha256";

CREATE UNIQUE INDEX IF NOT EXISTS "UX_TrustedDevices_ClinicId_DeviceId"
    ON public."TrustedDevices" ("ClinicId", "DeviceId");
CREATE INDEX IF NOT EXISTS "IX_TrustedDevices_ClinicId_UserId_Active"
    ON public."TrustedDevices" ("ClinicId", "UserId", "Active");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_SyncOperationReceipts_Clinic_Device_Client_Operation"
    ON public."SyncOperationReceipts" ("ClinicId", "DeviceId", "ClientId", "ClientOperationId");

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."TrustedDevices"'::regclass AND conname = 'FK_TrustedDevices_Clinics_ClinicId') THEN
        ALTER TABLE public."TrustedDevices" ADD CONSTRAINT "FK_TrustedDevices_Clinics_ClinicId"
            FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id") NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."TrustedDevices"'::regclass AND conname = 'FK_TrustedDevices_Staff_ClinicId_UserId') THEN
        ALTER TABLE public."TrustedDevices" ADD CONSTRAINT "FK_TrustedDevices_Staff_ClinicId_UserId"
            FOREIGN KEY ("ClinicId", "UserId") REFERENCES public."Staff" ("ClinicId", "Id") NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."SyncOperationReceipts"'::regclass AND conname = 'FK_SyncOperationReceipts_Clinics_ClinicId') THEN
        ALTER TABLE public."SyncOperationReceipts" ADD CONSTRAINT "FK_SyncOperationReceipts_Clinics_ClinicId"
            FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id") NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."SyncOperationReceipts"'::regclass AND conname = 'FK_SyncOperationReceipts_TrustedDevices_ClinicId_DeviceId') THEN
        ALTER TABLE public."SyncOperationReceipts" ADD CONSTRAINT "FK_SyncOperationReceipts_TrustedDevices_ClinicId_DeviceId"
            FOREIGN KEY ("ClinicId", "DeviceId")
            REFERENCES public."TrustedDevices" ("ClinicId", "DeviceId") NOT VALID;
    END IF;
END
$$;

ALTER TABLE public."TrustedDevices" VALIDATE CONSTRAINT "FK_TrustedDevices_Clinics_ClinicId";
ALTER TABLE public."TrustedDevices" VALIDATE CONSTRAINT "FK_TrustedDevices_Staff_ClinicId_UserId";
ALTER TABLE public."SyncOperationReceipts" VALIDATE CONSTRAINT "FK_SyncOperationReceipts_Clinics_ClinicId";
ALTER TABLE public."SyncOperationReceipts" VALIDATE CONSTRAINT "FK_SyncOperationReceipts_TrustedDevices_ClinicId_DeviceId";

ALTER TABLE public."TrustedDevices" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."TrustedDevices" FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS clinic_isolation ON public."TrustedDevices";
DROP POLICY IF EXISTS clinic_isolation_floor ON public."TrustedDevices";
CREATE POLICY clinic_isolation ON public."TrustedDevices" AS PERMISSIVE FOR ALL TO dental_app, dental_migrator
    USING ("ClinicId" = (SELECT public.dental_current_clinic_id()))
    WITH CHECK ("ClinicId" = (SELECT public.dental_current_clinic_id()));
CREATE POLICY clinic_isolation_floor ON public."TrustedDevices" AS RESTRICTIVE FOR ALL TO PUBLIC
    USING ("ClinicId" = (SELECT public.dental_current_clinic_id()))
    WITH CHECK ("ClinicId" = (SELECT public.dental_current_clinic_id()));

ALTER TABLE public."SyncOperationReceipts" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."SyncOperationReceipts" FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS clinic_isolation ON public."SyncOperationReceipts";
DROP POLICY IF EXISTS clinic_isolation_floor ON public."SyncOperationReceipts";
CREATE POLICY clinic_isolation ON public."SyncOperationReceipts" AS PERMISSIVE FOR ALL TO dental_app, dental_migrator
    USING ("ClinicId" = (SELECT public.dental_current_clinic_id()))
    WITH CHECK ("ClinicId" = (SELECT public.dental_current_clinic_id()));
CREATE POLICY clinic_isolation_floor ON public."SyncOperationReceipts" AS RESTRICTIVE FOR ALL TO PUBLIC
    USING ("ClinicId" = (SELECT public.dental_current_clinic_id()))
    WITH CHECK ("ClinicId" = (SELECT public.dental_current_clinic_id()));

REVOKE ALL ON TABLE public."TrustedDevices", public."SyncOperationReceipts" FROM PUBLIC;
GRANT SELECT, INSERT, UPDATE ON TABLE public."TrustedDevices" TO dental_app;
GRANT SELECT, INSERT ON TABLE public."SyncOperationReceipts" TO dental_app;

COMMIT;
