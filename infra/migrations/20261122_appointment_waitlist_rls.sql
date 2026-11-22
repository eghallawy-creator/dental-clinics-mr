-- Persistent appointment waitlist with tenant-aware foreign keys and restrictive RLS.
-- Apply after 20261121_postgres_rls_tenant_isolation.sql as dental_migrator.
-- The API cannot access this relation without a valid signed clinic context.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '120s';

DO $migration$
BEGIN
    IF current_user <> 'dental_migrator' THEN
        RAISE EXCEPTION 'Run waitlist migration as dental_migrator, not %', current_user;
    END IF;
    IF to_regprocedure('public.dental_current_clinic_id()') IS NULL THEN
        RAISE EXCEPTION 'Apply the clinic RLS migration before the waitlist migration';
    END IF;
END;
$migration$;

CREATE UNIQUE INDEX IF NOT EXISTS "UX_Appointments_ClinicId_Id"
    ON public."Appointments" ("ClinicId", "Id");

CREATE TABLE IF NOT EXISTS public."AppointmentWaitlist" (
    "Id" uuid PRIMARY KEY,
    "ClinicId" uuid NOT NULL,
    "PatientId" uuid NOT NULL,
    "OperationId" uuid NOT NULL,
    "DentistId" uuid NULL,
    "PreferredDays" text[] NOT NULL DEFAULT ARRAY[]::text[],
    "PreferredTime" varchar(16) NOT NULL DEFAULT 'any',
    "ProcedureName" varchar(160) NOT NULL DEFAULT '',
    "Notes" varchar(500) NOT NULL DEFAULT '',
    "Status" varchar(16) NOT NULL DEFAULT 'active',
    "NotifiedAt" timestamp with time zone NULL,
    "BookedAt" timestamp with time zone NULL,
    "BookedAppointmentId" uuid NULL,
    "Version" integer NOT NULL DEFAULT 1,
    "CreatedAt" timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "UQ_AppointmentWaitlist_ClinicId_OperationId"
        UNIQUE ("ClinicId", "OperationId"),
    CONSTRAINT "CK_AppointmentWaitlist_PreferredDays"
        CHECK (
            cardinality("PreferredDays") <= 7
            AND "PreferredDays" <@ ARRAY[
                'MONDAY','TUESDAY','WEDNESDAY','THURSDAY','FRIDAY','SATURDAY','SUNDAY'
            ]::text[]
        ),
    CONSTRAINT "CK_AppointmentWaitlist_PreferredTime"
        CHECK ("PreferredTime" IN ('any','morning','afternoon','evening')),
    CONSTRAINT "CK_AppointmentWaitlist_Status"
        CHECK ("Status" IN ('active','notified','booked','cancelled')),
    CONSTRAINT "CK_AppointmentWaitlist_Version"
        CHECK ("Version" >= 1),
    CONSTRAINT "CK_AppointmentWaitlist_BookedState"
        CHECK (
            ("Status" = 'booked' AND "BookedAt" IS NOT NULL AND "BookedAppointmentId" IS NOT NULL)
            OR
            ("Status" <> 'booked' AND "BookedAt" IS NULL AND "BookedAppointmentId" IS NULL)
        ),
    CONSTRAINT "CK_AppointmentWaitlist_NotifiedState"
        CHECK ("Status" <> 'notified' OR "NotifiedAt" IS NOT NULL),
    CONSTRAINT "FK_AppointmentWaitlist_Clinics_ClinicId"
        FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id") ON DELETE RESTRICT,
    CONSTRAINT "FK_AppointmentWaitlist_Patients_ClinicId_PatientId"
        FOREIGN KEY ("ClinicId", "PatientId")
        REFERENCES public."Patients" ("ClinicId", "Id") ON DELETE RESTRICT,
    CONSTRAINT "FK_AppointmentWaitlist_Staff_ClinicId_DentistId"
        FOREIGN KEY ("ClinicId", "DentistId")
        REFERENCES public."Staff" ("ClinicId", "Id") ON DELETE RESTRICT,
    CONSTRAINT "FK_AppointmentWaitlist_Appointments_ClinicId_BookedAppointmentId"
        FOREIGN KEY ("ClinicId", "BookedAppointmentId")
        REFERENCES public."Appointments" ("ClinicId", "Id") ON DELETE RESTRICT
);

CREATE INDEX IF NOT EXISTS "IX_AppointmentWaitlist_ClinicId_Status_CreatedAt"
    ON public."AppointmentWaitlist" ("ClinicId", "Status", "CreatedAt");
CREATE INDEX IF NOT EXISTS "IX_AppointmentWaitlist_ClinicId_PatientId_Status"
    ON public."AppointmentWaitlist" ("ClinicId", "PatientId", "Status");

ALTER TABLE public."AppointmentWaitlist" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."AppointmentWaitlist" FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS clinic_isolation ON public."AppointmentWaitlist";
DROP POLICY IF EXISTS clinic_isolation_floor ON public."AppointmentWaitlist";
CREATE POLICY clinic_isolation ON public."AppointmentWaitlist"
    AS PERMISSIVE FOR ALL TO dental_app, dental_migrator
    USING ("ClinicId" = (SELECT public.dental_current_clinic_id()))
    WITH CHECK ("ClinicId" = (SELECT public.dental_current_clinic_id()));
CREATE POLICY clinic_isolation_floor ON public."AppointmentWaitlist"
    AS RESTRICTIVE FOR ALL TO PUBLIC
    USING ("ClinicId" = (SELECT public.dental_current_clinic_id()))
    WITH CHECK ("ClinicId" = (SELECT public.dental_current_clinic_id()));

REVOKE ALL ON TABLE public."AppointmentWaitlist" FROM PUBLIC;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public."AppointmentWaitlist" TO dental_app;

COMMENT ON TABLE public."AppointmentWaitlist" IS
    'Tenant-scoped operational appointment waitlist; notes must not contain clinical diagnoses or treatment notes.';

COMMIT;
