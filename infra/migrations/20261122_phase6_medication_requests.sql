BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $phase6_preflight$
BEGIN
    IF current_user <> 'dental_migrator' THEN
        RAISE EXCEPTION 'Run this migration as dental_migrator, not %', current_user;
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pg_roles
        WHERE rolname = current_user AND NOT rolsuper AND NOT rolbypassrls
    ) THEN
        RAISE EXCEPTION 'dental_migrator must not be superuser or BYPASSRLS';
    END IF;
    IF to_regclass('public."Clinics"') IS NULL
       OR to_regclass('public."Patients"') IS NULL
       OR to_regclass('public."Staff"') IS NULL
       OR to_regprocedure('public.dental_current_clinic_id()') IS NULL THEN
        RAISE EXCEPTION 'Core clinic, patient, staff and RLS objects must exist before medication migration';
    END IF;
END;
$phase6_preflight$;

CREATE TABLE IF NOT EXISTS public."MedicationRequests" (
    "Id" uuid NOT NULL CONSTRAINT "PK_MedicationRequests" PRIMARY KEY,
    "ClinicId" uuid NOT NULL, "PatientId" uuid NOT NULL, "PrescriberId" uuid NOT NULL,
    "OperationId" uuid NOT NULL, "MedicationCode" varchar(64) NULL,
    "MedicationName" varchar(200) NOT NULL, "Strength" varchar(80) NOT NULL,
    "Form" varchar(80) NOT NULL, "Dose" varchar(120) NOT NULL, "Route" varchar(80) NOT NULL,
    "Frequency" varchar(120) NOT NULL, "DurationDays" integer NOT NULL,
    "Quantity" numeric(12,3) NOT NULL, "QuantityUnit" varchar(24) NOT NULL,
    "RefillsAllowed" integer NOT NULL, "Instructions" varchar(1000) NOT NULL DEFAULT '',
    "Intent" varchar(24) NOT NULL DEFAULT 'order', "Priority" varchar(16) NOT NULL DEFAULT 'routine',
    "SubstitutionAllowed" boolean NOT NULL DEFAULT false, "Status" varchar(24) NOT NULL DEFAULT 'draft',
    "StatusReason" varchar(500) NULL, "AuthoredAt" timestamp with time zone NOT NULL,
    "ValidUntil" timestamp with time zone NULL, "SignedAt" timestamp with time zone NULL,
    "Version" integer NOT NULL DEFAULT 1, "CreatedAt" timestamp with time zone NOT NULL,
    "UpdatedAt" timestamp with time zone NOT NULL,
    CONSTRAINT "CK_MedicationRequests_ClinicId" CHECK ("ClinicId" <> '00000000-0000-0000-0000-000000000000'::uuid),
    CONSTRAINT "CK_MedicationRequests_Intent" CHECK ("Intent" = 'order'),
    CONSTRAINT "CK_MedicationRequests_RequiredText" CHECK (char_length(btrim("MedicationName")) BETWEEN 1 AND 200 AND char_length(btrim("Strength")) BETWEEN 1 AND 80 AND char_length(btrim("Form")) BETWEEN 1 AND 80 AND char_length(btrim("Dose")) BETWEEN 1 AND 120 AND char_length(btrim("Route")) BETWEEN 1 AND 80 AND char_length(btrim("Frequency")) BETWEEN 1 AND 120 AND char_length(btrim("QuantityUnit")) BETWEEN 1 AND 24),
    CONSTRAINT "CK_MedicationRequests_Status" CHECK ("Status" IN ('draft','active','on_hold','cancelled','completed','entered_in_error')),
    CONSTRAINT "CK_MedicationRequests_DurationDays" CHECK ("DurationDays" BETWEEN 1 AND 365),
    CONSTRAINT "CK_MedicationRequests_Quantity" CHECK ("Quantity" > 0 AND "Quantity" <= 10000),
    CONSTRAINT "CK_MedicationRequests_RefillsAllowed" CHECK ("RefillsAllowed" BETWEEN 0 AND 12),
    CONSTRAINT "CK_MedicationRequests_Priority" CHECK ("Priority" IN ('routine','urgent','asap')),
    CONSTRAINT "CK_MedicationRequests_ValidUntil" CHECK ("ValidUntil" IS NULL OR "ValidUntil" > "AuthoredAt"),
    CONSTRAINT "CK_MedicationRequests_SignatureState" CHECK (("Status" <> 'draft' OR "SignedAt" IS NULL) AND ("Status" NOT IN ('active','completed') OR "SignedAt" IS NOT NULL)),
    CONSTRAINT "CK_MedicationRequests_Version" CHECK ("Version" >= 1),
    CONSTRAINT "FK_MedicationRequests_Clinics_ClinicId"
        FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id") ON DELETE RESTRICT,
    CONSTRAINT "FK_MedicationRequests_Patients_ClinicId_PatientId"
        FOREIGN KEY ("ClinicId","PatientId") REFERENCES public."Patients" ("ClinicId","Id") ON DELETE RESTRICT,
    CONSTRAINT "FK_MedicationRequests_Staff_ClinicId_PrescriberId"
        FOREIGN KEY ("ClinicId","PrescriberId") REFERENCES public."Staff" ("ClinicId","Id") ON DELETE RESTRICT
);
CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicationRequests_ClinicId_Id"
    ON public."MedicationRequests" ("ClinicId","Id");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicationRequests_ClinicId_OperationId" ON public."MedicationRequests" ("ClinicId","OperationId");
CREATE INDEX IF NOT EXISTS "IX_MedicationRequests_ClinicId_PatientId_AuthoredAt" ON public."MedicationRequests" ("ClinicId","PatientId","AuthoredAt" DESC);
CREATE INDEX IF NOT EXISTS "IX_MedicationRequests_ClinicId_Status_AuthoredAt" ON public."MedicationRequests" ("ClinicId","Status","AuthoredAt" DESC);
CREATE INDEX IF NOT EXISTS "IX_MedicationRequests_ClinicId_PrescriberId" ON public."MedicationRequests" ("ClinicId","PrescriberId");
DO $phase6$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."MedicationRequests"'::regclass AND conname='CK_MedicationRequests_ClinicId') THEN
        ALTER TABLE public."MedicationRequests" ADD CONSTRAINT "CK_MedicationRequests_ClinicId"
            CHECK ("ClinicId" <> '00000000-0000-0000-0000-000000000000'::uuid);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."MedicationRequests"'::regclass AND conname='CK_MedicationRequests_Intent') THEN
        ALTER TABLE public."MedicationRequests" ADD CONSTRAINT "CK_MedicationRequests_Intent"
            CHECK ("Intent" = 'order');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."MedicationRequests"'::regclass AND conname='CK_MedicationRequests_RequiredText') THEN
        ALTER TABLE public."MedicationRequests" ADD CONSTRAINT "CK_MedicationRequests_RequiredText"
            CHECK (char_length(btrim("MedicationName")) BETWEEN 1 AND 200 AND char_length(btrim("Strength")) BETWEEN 1 AND 80 AND char_length(btrim("Form")) BETWEEN 1 AND 80 AND char_length(btrim("Dose")) BETWEEN 1 AND 120 AND char_length(btrim("Route")) BETWEEN 1 AND 80 AND char_length(btrim("Frequency")) BETWEEN 1 AND 120 AND char_length(btrim("QuantityUnit")) BETWEEN 1 AND 24);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."MedicationRequests"'::regclass AND contype='p') THEN
        ALTER TABLE public."MedicationRequests"
            ADD CONSTRAINT "PK_MedicationRequests" PRIMARY KEY ("Id");
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."MedicationRequests"'::regclass AND conname='CK_MedicationRequests_Status') THEN
        ALTER TABLE public."MedicationRequests" ADD CONSTRAINT "CK_MedicationRequests_Status"
            CHECK ("Status" IN ('draft','active','on_hold','cancelled','completed','entered_in_error'));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."MedicationRequests"'::regclass AND conname='CK_MedicationRequests_DurationDays') THEN
        ALTER TABLE public."MedicationRequests" ADD CONSTRAINT "CK_MedicationRequests_DurationDays"
            CHECK ("DurationDays" BETWEEN 1 AND 365);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."MedicationRequests"'::regclass AND conname='CK_MedicationRequests_Quantity') THEN
        ALTER TABLE public."MedicationRequests" ADD CONSTRAINT "CK_MedicationRequests_Quantity"
            CHECK ("Quantity" > 0 AND "Quantity" <= 10000);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."MedicationRequests"'::regclass AND conname='CK_MedicationRequests_RefillsAllowed') THEN
        ALTER TABLE public."MedicationRequests" ADD CONSTRAINT "CK_MedicationRequests_RefillsAllowed"
            CHECK ("RefillsAllowed" BETWEEN 0 AND 12);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."MedicationRequests"'::regclass AND conname='CK_MedicationRequests_Priority') THEN
        ALTER TABLE public."MedicationRequests" ADD CONSTRAINT "CK_MedicationRequests_Priority"
            CHECK ("Priority" IN ('routine','urgent','asap'));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."MedicationRequests"'::regclass AND conname='CK_MedicationRequests_ValidUntil') THEN
        ALTER TABLE public."MedicationRequests" ADD CONSTRAINT "CK_MedicationRequests_ValidUntil"
            CHECK ("ValidUntil" IS NULL OR "ValidUntil" > "AuthoredAt");
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."MedicationRequests"'::regclass AND conname='CK_MedicationRequests_SignatureState') THEN
        ALTER TABLE public."MedicationRequests" ADD CONSTRAINT "CK_MedicationRequests_SignatureState"
            CHECK (("Status" <> 'draft' OR "SignedAt" IS NULL) AND ("Status" NOT IN ('active','completed') OR "SignedAt" IS NOT NULL));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."MedicationRequests"'::regclass AND conname='CK_MedicationRequests_Version') THEN
        ALTER TABLE public."MedicationRequests" ADD CONSTRAINT "CK_MedicationRequests_Version"
            CHECK ("Version" >= 1);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."MedicationRequests"'::regclass AND conname='FK_MedicationRequests_Clinics_ClinicId') THEN
        ALTER TABLE public."MedicationRequests" ADD CONSTRAINT "FK_MedicationRequests_Clinics_ClinicId"
            FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id") ON DELETE RESTRICT;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."MedicationRequests"'::regclass AND conname='FK_MedicationRequests_Patients_ClinicId_PatientId') THEN
        ALTER TABLE public."MedicationRequests" ADD CONSTRAINT "FK_MedicationRequests_Patients_ClinicId_PatientId"
            FOREIGN KEY ("ClinicId","PatientId") REFERENCES public."Patients" ("ClinicId","Id") ON DELETE RESTRICT;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."MedicationRequests"'::regclass AND conname='FK_MedicationRequests_Staff_ClinicId_PrescriberId') THEN
        ALTER TABLE public."MedicationRequests" ADD CONSTRAINT "FK_MedicationRequests_Staff_ClinicId_PrescriberId"
            FOREIGN KEY ("ClinicId","PrescriberId") REFERENCES public."Staff" ("ClinicId","Id") ON DELETE RESTRICT;
    END IF;
END;
$phase6$;

ALTER TABLE public."MedicationRequests" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."MedicationRequests" FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS clinic_isolation ON public."MedicationRequests";
DROP POLICY IF EXISTS clinic_isolation_floor ON public."MedicationRequests";
CREATE POLICY clinic_isolation ON public."MedicationRequests"
    AS PERMISSIVE FOR ALL TO dental_app, dental_migrator
    USING ("ClinicId" = (SELECT public.dental_current_clinic_id()))
    WITH CHECK ("ClinicId" = (SELECT public.dental_current_clinic_id()));
CREATE POLICY clinic_isolation_floor ON public."MedicationRequests"
    AS RESTRICTIVE FOR ALL TO PUBLIC
    USING ("ClinicId" = (SELECT public.dental_current_clinic_id()))
    WITH CHECK ("ClinicId" = (SELECT public.dental_current_clinic_id()));
REVOKE ALL ON TABLE public."MedicationRequests" FROM PUBLIC;
REVOKE ALL ON TABLE public."MedicationRequests" FROM dental_app;
GRANT SELECT, INSERT ON TABLE public."MedicationRequests" TO dental_app;
GRANT UPDATE ("Status","StatusReason","SignedAt","Version","UpdatedAt") ON TABLE public."MedicationRequests" TO dental_app;
COMMIT;
