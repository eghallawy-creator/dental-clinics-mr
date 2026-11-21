-- Dental Clinics MR: additive platform subscription catalogue and history.
-- Apply only after taking a verified PostgreSQL backup. No payment provider is configured.
BEGIN;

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

COMMIT;
