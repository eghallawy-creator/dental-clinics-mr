-- Dental Clinics MR: additive platform subscription catalogue and history.
-- Apply only after taking a verified PostgreSQL backup. No payment provider is configured.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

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

-- Ensure these invariants also exist when the tables predate this migration
-- (for example, they were first created by the Development EnsureCreated bootstrap).
DO $$
BEGIN
    -- CREATE TABLE IF NOT EXISTS does not repair constraints on an older table.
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

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conrelid = 'public."SubscriptionPlans"'::regclass
          AND conname = 'CK_SubscriptionPlans_Code_Format'
    ) THEN
        ALTER TABLE public."SubscriptionPlans"
            ADD CONSTRAINT "CK_SubscriptionPlans_Code_Format"
            CHECK (
                char_length("Code") BETWEEN 2 AND 32
                AND left("Code", 1) ~ '^[a-z]'
                AND regexp_replace("Code", '[a-z0-9-]', '', 'g') = ''
                AND "Code" NOT LIKE '%--%'
                AND "Code" NOT LIKE '%-'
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

COMMIT;
