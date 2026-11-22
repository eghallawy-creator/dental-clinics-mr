-- Additive device registry for short-lived PowerSync credentials.
-- Review against the production schema and backup/restore plan before applying.
-- This is not a replacement for the missing EF Core migration baseline.
CREATE TABLE IF NOT EXISTS "SyncDevices" (
    "Id" uuid NOT NULL CONSTRAINT "PK_SyncDevices" PRIMARY KEY,
    "ClinicId" uuid NOT NULL,
    "StaffId" uuid NOT NULL,
    "DeviceName" character varying(80) NOT NULL,
    "CreatedAt" timestamp with time zone NOT NULL,
    "LastSeenAt" timestamp with time zone NOT NULL,
    "RevokedAt" timestamp with time zone NULL
);

CREATE INDEX IF NOT EXISTS "IX_SyncDevices_ClinicId_StaffId_RevokedAt"
    ON "SyncDevices" ("ClinicId", "StaffId", "RevokedAt");

-- Device IDs are globally unique. The API additionally checks clinic + staff ownership
-- and never accepts clinic identity from a client-supplied field.
