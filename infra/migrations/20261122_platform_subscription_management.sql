-- Dental Clinics MR: additive platform subscription catalogue and history.
-- Apply only after taking a verified PostgreSQL backup. No payment provider is configured.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $
BEGIN
    IF current_user <> 'dental_migrator' THEN
        RAISE EXCEPTION 'Run this migration as dental_migrator, not %', current_user;
    END IF;
    IF to_regclass('public."Clinics"') IS NULL THEN
        RAISE EXCEPTION 'The core Clinics table must exist before subscription tables are created';
    END IF;
END
$;

CREATE TABLE IF NOT EXISTS public."SubscriptionPlans" (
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
    ON public."SubscriptionPlans" ("Code");

CREATE TABLE IF NOT EXISTS public."ClinicSubscriptions" (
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
        FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id") ON DELETE RESTRICT,
    CONSTRAINT "FK_ClinicSubscriptions_SubscriptionPlans_PlanId"
        FOREIGN KEY ("PlanId") REFERENCES public."SubscriptionPlans" ("Id") ON DELETE RESTRICT
);
CREATE UNIQUE INDEX IF NOT EXISTS "IX_ClinicSubscriptions_ClinicId_Current"
    ON public."ClinicSubscriptions" ("ClinicId") WHERE "IsCurrent" = TRUE;
CREATE INDEX IF NOT EXISTS "IX_ClinicSubscriptions_Status_IsCurrent_UpdatedAt"
    ON public."ClinicSubscriptions" ("Status", "IsCurrent", "UpdatedAt");

-- Ensure these invariants also exist when the tables predate this migration
-- (for example, they were first created by the Development EnsureCreated bootstrap).
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conrelid = 'public."SubscriptionPlans"'::regclass
          AND conname = 'CK_SubscriptionPlans_Code_Format'
    ) THEN
        ALTER TABLE public."SubscriptionPlans"
            ADD CONSTRAINT "CK_SubscriptionPlans_Code_Format"
            CHECK (
                "Code" ~ '^[a-z][a-z0-9]*(-[a-z0-9]+)*$'
                AND char_length("Code") BETWEEN 2 AND 32
            );
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conrelid = 'public."SubscriptionPlans"'::regclass
          AND conname = 'CK_SubscriptionPlans_Name_NotBlank'
    ) THEN
        ALTER TABLE public."SubscriptionPlans"
            ADD CONSTRAINT "CK_SubscriptionPlans_Name_NotBlank"
            CHECK (char_length(btrim("Name")) BETWEEN 1 AND 120);
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conrelid = 'public."SubscriptionPlans"'::regclass
          AND conname = 'CK_SubscriptionPlans_MonthlyPriceMru_Range'
    ) THEN
        ALTER TABLE public."SubscriptionPlans"
            ADD CONSTRAINT "CK_SubscriptionPlans_MonthlyPriceMru_Range"
            CHECK ("MonthlyPriceMru" BETWEEN 0 AND 100000000);
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conrelid = 'public."SubscriptionPlans"'::regclass
          AND conname = 'CK_SubscriptionPlans_MaxUsers_Range'
    ) THEN
        ALTER TABLE public."SubscriptionPlans"
            ADD CONSTRAINT "CK_SubscriptionPlans_MaxUsers_Range"
            CHECK ("MaxUsers" BETWEEN 1 AND 500);
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conrelid = 'public."ClinicSubscriptions"'::regclass
          AND conname = 'CK_ClinicSubscriptions_Status'
    ) THEN
        ALTER TABLE public."ClinicSubscriptions"
            ADD CONSTRAINT "CK_ClinicSubscriptions_Status"
            CHECK ("Status" IN ('trial','active','past_due','cancelled','expired','replaced'));
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conrelid = 'public."ClinicSubscriptions"'::regclass
          AND conname = 'CK_ClinicSubscriptions_MonthlyPriceMru_Range'
    ) THEN
        ALTER TABLE public."ClinicSubscriptions"
            ADD CONSTRAINT "CK_ClinicSubscriptions_MonthlyPriceMru_Range"
            CHECK ("MonthlyPriceMru" BETWEEN 0 AND 100000000);
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conrelid = 'public."ClinicSubscriptions"'::regclass
          AND conname = 'CK_ClinicSubscriptions_MaxUsers_Range'
    ) THEN
        ALTER TABLE public."ClinicSubscriptions"
            ADD CONSTRAINT "CK_ClinicSubscriptions_MaxUsers_Range"
            CHECK ("MaxUsers" BETWEEN 1 AND 500);
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conrelid = 'public."ClinicSubscriptions"'::regclass
          AND conname = 'CK_ClinicSubscriptions_EndsAt_AfterStartsAt'
    ) THEN
        ALTER TABLE public."ClinicSubscriptions"
            ADD CONSTRAINT "CK_ClinicSubscriptions_EndsAt_AfterStartsAt"
            CHECK ("EndsAt" IS NULL OR "EndsAt" > "StartsAt");
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conrelid = 'public."ClinicSubscriptions"'::regclass
          AND conname = 'CK_ClinicSubscriptions_TrialEndsAt_AfterStartsAt'
    ) THEN
        ALTER TABLE public."ClinicSubscriptions"
            ADD CONSTRAINT "CK_ClinicSubscriptions_TrialEndsAt_AfterStartsAt"
            CHECK ("TrialEndsAt" IS NULL OR "TrialEndsAt" > "StartsAt");
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conrelid = 'public."ClinicSubscriptions"'::regclass
          AND conname = 'CK_ClinicSubscriptions_TrialRequiresEnd'
    ) THEN
        ALTER TABLE public."ClinicSubscriptions"
            ADD CONSTRAINT "CK_ClinicSubscriptions_TrialRequiresEnd"
            CHECK ("Status" <> 'trial' OR "TrialEndsAt" IS NOT NULL);
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conrelid = 'public."ClinicSubscriptions"'::regclass
          AND conname = 'CK_ClinicSubscriptions_EndsAt_AfterTrialEndsAt'
    ) THEN
        ALTER TABLE public."ClinicSubscriptions"
            ADD CONSTRAINT "CK_ClinicSubscriptions_EndsAt_AfterTrialEndsAt"
            CHECK ("EndsAt" IS NULL OR "TrialEndsAt" IS NULL OR "EndsAt" >= "TrialEndsAt");
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conrelid = 'public."ClinicSubscriptions"'::regclass
          AND conname = 'CK_ClinicSubscriptions_CurrentStatus'
    ) THEN
        ALTER TABLE public."ClinicSubscriptions"
            ADD CONSTRAINT "CK_ClinicSubscriptions_CurrentStatus"
            CHECK (NOT "IsCurrent" OR "Status" NOT IN ('cancelled','expired','replaced'));
    END IF;
END
$$;

-- The tables may have been created earlier by the Development bootstrap. Ensure
-- the same validated foreign keys exist in that case; the startup RLS guard checks
-- these exact constraint names before the API is allowed to serve traffic.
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
            ON DELETE RESTRICT NOT VALID;
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conrelid = 'public."ClinicSubscriptions"'::regclass
          AND conname = 'FK_ClinicSubscriptions_SubscriptionPlans_PlanId'
    ) THEN
        ALTER TABLE public."ClinicSubscriptions"
            ADD CONSTRAINT "FK_ClinicSubscriptions_SubscriptionPlans_PlanId"
            FOREIGN KEY ("PlanId") REFERENCES public."SubscriptionPlans" ("Id")
            ON DELETE RESTRICT NOT VALID;
    END IF;
END
$$;

ALTER TABLE public."ClinicSubscriptions"
    VALIDATE CONSTRAINT "FK_ClinicSubscriptions_Clinics_ClinicId";
ALTER TABLE public."ClinicSubscriptions"
    VALIDATE CONSTRAINT "FK_ClinicSubscriptions_SubscriptionPlans_PlanId";

CREATE INDEX IF NOT EXISTS "IX_ClinicSubscriptions_PlanId"
    ON public."ClinicSubscriptions" ("PlanId");

COMMIT;
