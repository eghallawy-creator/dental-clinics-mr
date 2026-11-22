using Microsoft.EntityFrameworkCore;

namespace Dental.Api;

/// <summary>
/// Additive schema bootstrap for the synthetic Development environment only.
/// Production must apply the reviewed SQL migration through the deployment process.
/// </summary>
public static class PlatformSchemaBootstrap
{
    public static Task<int> EnsureDevelopmentSchemaAsync(DentalDb db) =>
        db.Database.ExecuteSqlRawAsync("""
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
            """);
}
