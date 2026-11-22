-- Idempotent PostgreSQL schema addition for clinic-scoped object metadata.
-- Apply through the controlled migration runner before enabling ObjectStorage in production.
-- This script creates metadata only; it never copies or deletes object bytes.
BEGIN;

CREATE TABLE IF NOT EXISTS "ClinicalFiles" (
    "Id" uuid NOT NULL,
    "ClinicId" uuid NOT NULL,
    "PatientId" uuid NOT NULL,
    "AuthorId" uuid NOT NULL,
    "OperationId" uuid NOT NULL,
    "MediaType" character varying(120) NOT NULL,
    "ByteLength" bigint NOT NULL,
    "Sha256Hex" character varying(64) NOT NULL,
    "State" character varying(24) NOT NULL,
    "CreatedAt" timestamp with time zone NOT NULL,
    "VerifiedAt" timestamp with time zone NULL,
    "Version" integer NOT NULL DEFAULT 1,
    CONSTRAINT "PK_ClinicalFiles" PRIMARY KEY ("Id"),
    CONSTRAINT "CK_ClinicalFiles_ByteLength_Positive" CHECK ("ByteLength" > 0),
    CONSTRAINT "CK_ClinicalFiles_Sha256Hex" CHECK ("Sha256Hex" ~ '^[0-9A-Fa-f]{64}$'),
    CONSTRAINT "CK_ClinicalFiles_State" CHECK ("State" IN ('uploading','quarantined','scanning','available','rejected','failed'))
);

CREATE UNIQUE INDEX IF NOT EXISTS "IX_ClinicalFiles_TenantId_OperationId"
    ON "ClinicalFiles" ("ClinicId", "OperationId");

CREATE INDEX IF NOT EXISTS "IX_ClinicalFiles_TenantId_PatientId_CreatedAt"
    ON "ClinicalFiles" ("ClinicId", "PatientId", "CreatedAt" DESC);

COMMIT;
