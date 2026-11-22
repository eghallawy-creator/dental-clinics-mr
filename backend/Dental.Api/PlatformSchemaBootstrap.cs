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

            CREATE TABLE IF NOT EXISTS "SubscriptionPlans" (
                "Id" uuid NOT NULL CONSTRAINT "PK_SubscriptionPlans" PRIMARY KEY,
                "Code" character varying(32) NOT NULL,
                "Name" character varying(120) NOT NULL,
                "Description" character varying(500) NULL,
                "MonthlyPriceMru" numeric(18,2) NOT NULL,
                "MaxUsers" integer NOT NULL,
                "Active" boolean NOT NULL,
                "CreatedAt" timestamp with time zone NOT NULL,
                "UpdatedAt" timestamp with time zone NOT NULL
            );
            CREATE UNIQUE INDEX IF NOT EXISTS "IX_SubscriptionPlans_Code"
                ON "SubscriptionPlans" ("Code");

            CREATE TABLE IF NOT EXISTS "ClinicSubscriptions" (
                "Id" uuid NOT NULL CONSTRAINT "PK_ClinicSubscriptions" PRIMARY KEY,
                "ClinicId" uuid NOT NULL,
                "PlanId" uuid NOT NULL,
                "Status" character varying(16) NOT NULL,
                "MonthlyPriceMru" numeric(18,2) NOT NULL,
                "MaxUsers" integer NOT NULL,
                "StartsAt" timestamp with time zone NOT NULL,
                "TrialEndsAt" timestamp with time zone NULL,
                "EndsAt" timestamp with time zone NULL,
                "IsCurrent" boolean NOT NULL,
                "CreatedAt" timestamp with time zone NOT NULL,
                "UpdatedAt" timestamp with time zone NOT NULL,
                CONSTRAINT "FK_ClinicSubscriptions_Clinics_ClinicId"
                    FOREIGN KEY ("ClinicId") REFERENCES "Clinics" ("Id") ON DELETE RESTRICT,
                CONSTRAINT "FK_ClinicSubscriptions_SubscriptionPlans_PlanId"
                    FOREIGN KEY ("PlanId") REFERENCES "SubscriptionPlans" ("Id") ON DELETE RESTRICT
            );
            CREATE UNIQUE INDEX IF NOT EXISTS "IX_ClinicSubscriptions_ClinicId_Current"
                ON "ClinicSubscriptions" ("ClinicId") WHERE "IsCurrent" = TRUE;
            CREATE INDEX IF NOT EXISTS "IX_ClinicSubscriptions_Status_IsCurrent_UpdatedAt"
                ON "ClinicSubscriptions" ("Status", "IsCurrent", "UpdatedAt");

            -- Repair missing FKs when EnsureCreated encounters a table from an older model.
            DO $$
            BEGIN
                IF NOT EXISTS (
                    SELECT 1 FROM pg_constraint
                    WHERE conrelid = 'public."ClinicSubscriptions"'::regclass
                      AND conname = 'FK_ClinicSubscriptions_Clinics_ClinicId'
                ) THEN
                    ALTER TABLE public."ClinicSubscriptions"
                        ADD CONSTRAINT "FK_ClinicSubscriptions_Clinics_ClinicId"
                        FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id")
                        ON DELETE RESTRICT;
                END IF;
                IF NOT EXISTS (
                    SELECT 1 FROM pg_constraint
                    WHERE conrelid = 'public."ClinicSubscriptions"'::regclass
                      AND conname = 'FK_ClinicSubscriptions_SubscriptionPlans_PlanId'
                ) THEN
                    ALTER TABLE public."ClinicSubscriptions"
                        ADD CONSTRAINT "FK_ClinicSubscriptions_SubscriptionPlans_PlanId"
                        FOREIGN KEY ("PlanId") REFERENCES public."SubscriptionPlans" ("Id")
                        ON DELETE RESTRICT;
                END IF;
            END
            $$;
            """);
}
