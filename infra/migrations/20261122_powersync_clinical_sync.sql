-- Additive PowerSync production-schema draft.
-- Review against the exact PostgreSQL schema and tenant RLS policies before applying.
-- This is not a substitute for the missing EF Core migration baseline.
BEGIN;

CREATE TABLE IF NOT EXISTS "TrustedDevices" (
    "Id" uuid NOT NULL CONSTRAINT "PK_TrustedDevices" PRIMARY KEY,
    "ClinicId" uuid NOT NULL,
    "UserId" uuid NOT NULL,
    "DeviceId" uuid NOT NULL,
    "DeviceName" character varying(100) NOT NULL,
    "SecretKeyVersion" character varying(16) NOT NULL,
    "SecretNonce" bytea NOT NULL,
    "SecretCiphertext" bytea NOT NULL,
    "SecretTag" bytea NOT NULL,
    "Active" boolean NOT NULL DEFAULT TRUE,
    "Version" integer NOT NULL DEFAULT 1,
    "LastLeaseIssuedAtUnixSeconds" bigint NOT NULL DEFAULT 0,
    "CreatedAt" timestamp with time zone NOT NULL,
    "LastSeenAt" timestamp with time zone NOT NULL,
    "RevokedAt" timestamp with time zone NULL
);

CREATE UNIQUE INDEX IF NOT EXISTS "UX_TrustedDevices_ClinicId_DeviceId"
    ON "TrustedDevices" ("ClinicId", "DeviceId");
CREATE INDEX IF NOT EXISTS "IX_TrustedDevices_ClinicId_UserId_Active"
    ON "TrustedDevices" ("ClinicId", "UserId", "Active");

CREATE TABLE IF NOT EXISTS "SyncOperationReceipts" (
    "Id" uuid NOT NULL CONSTRAINT "PK_SyncOperationReceipts" PRIMARY KEY,
    "ClinicId" uuid NOT NULL,
    "DeviceId" uuid NOT NULL,
    "ClientId" uuid NOT NULL,
    "ClientOperationId" integer NOT NULL,
    "OperationId" uuid NOT NULL,
    "PayloadSha256" character varying(64) NOT NULL,
    "CreatedAt" timestamp with time zone NOT NULL
);

ALTER TABLE "SyncOperationReceipts"
    ADD COLUMN IF NOT EXISTS "OperationId" uuid;
UPDATE "SyncOperationReceipts"
    SET "OperationId" = gen_random_uuid()
    WHERE "OperationId" IS NULL;
ALTER TABLE "SyncOperationReceipts"
    ALTER COLUMN "OperationId" SET NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS "UX_SyncOperationReceipts_Clinic_Device_Client_Operation"
    ON "SyncOperationReceipts" ("ClinicId", "DeviceId", "ClientId", "ClientOperationId");
-- A stable operation UUID is clinic-global so replay from a replacement
-- device cannot apply the same clinical mutation twice.
DO $receipt_guard$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM "SyncOperationReceipts"
        GROUP BY "ClinicId", "OperationId"
        HAVING COUNT(*) > 1
    ) THEN
        RAISE EXCEPTION 'Duplicate clinic operation receipts require manual reconciliation before PowerSync migration';
    END IF;
END $receipt_guard$;

DROP INDEX IF EXISTS "UX_SyncOperationReceipts_Clinic_Device_Operation";
CREATE UNIQUE INDEX IF NOT EXISTS "UX_SyncOperationReceipts_Clinic_Operation"
    ON "SyncOperationReceipts" ("ClinicId", "OperationId");

ALTER TABLE "Visits"
    ADD COLUMN IF NOT EXISTS "OperationId" uuid;
UPDATE "Visits"
    SET "OperationId" = gen_random_uuid()
    WHERE "OperationId" IS NULL;
ALTER TABLE "Visits"
    ALTER COLUMN "OperationId" SET NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS "UX_Visits_Clinic_Operation"
    ON "Visits" ("ClinicId", "OperationId");

COMMIT;
