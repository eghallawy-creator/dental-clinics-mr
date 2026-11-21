-- Dental Clinics MR: additive platform control-plane schema.
-- Apply through a reviewed deployment/migration process; never run against production
-- until the migration baseline and backup/restore gates are approved.

ALTER TABLE IF EXISTS "Clinics"
    ADD COLUMN IF NOT EXISTS "Status" character varying(16) NOT NULL DEFAULT 'active';
ALTER TABLE IF EXISTS "Clinics"
    ADD COLUMN IF NOT EXISTS "SuspendedAt" timestamp with time zone NULL;
ALTER TABLE IF EXISTS "Clinics"
    ADD COLUMN IF NOT EXISTS "SuspensionReason" character varying(300) NULL;
ALTER TABLE IF EXISTS "Clinics"
    ADD COLUMN IF NOT EXISTS "Version" integer NOT NULL DEFAULT 1;

CREATE TABLE IF NOT EXISTS "PlatformAdmins" (
    "Id" uuid NOT NULL CONSTRAINT "PK_PlatformAdmins" PRIMARY KEY,
    "DisplayName" character varying(160) NOT NULL,
    "EmailNormalized" character varying(254) NOT NULL,
    "PasswordHash" character varying(512) NOT NULL,
    "Active" boolean NOT NULL,
    "CreatedAt" timestamp with time zone NOT NULL
);
CREATE UNIQUE INDEX IF NOT EXISTS "IX_PlatformAdmins_EmailNormalized"
    ON "PlatformAdmins" ("EmailNormalized");

CREATE TABLE IF NOT EXISTS "PlatformAuditEvents" (
    "Id" uuid NOT NULL CONSTRAINT "PK_PlatformAuditEvents" PRIMARY KEY,
    "ActorId" uuid NOT NULL,
    "ClinicId" uuid NULL,
    "Action" character varying(80) NOT NULL,
    "Reason" character varying(300) NOT NULL,
    "Timestamp" timestamp with time zone NOT NULL
);
CREATE INDEX IF NOT EXISTS "IX_PlatformAuditEvents_Timestamp_Id"
    ON "PlatformAuditEvents" ("Timestamp", "Id");
