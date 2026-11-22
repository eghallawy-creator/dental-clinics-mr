-- PostgreSQL RLS hardening for Dental Clinics MR.
-- Apply as dental_migrator after the reviewed role bootstrap and after the EF/Development
-- schema exists. This is additive: existing ClinicId UUID columns and table names remain.
-- If legacy rows violate the new composite references, VALIDATE CONSTRAINT fails and the
-- transaction rolls back; repair the data under an approved maintenance window first.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '180s';

DO $$
BEGIN
    IF current_user <> 'dental_migrator' THEN
        RAISE EXCEPTION 'Run this migration as dental_migrator, not %', current_user;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'dental_auth_definer' AND rolbypassrls AND NOT rolcanlogin) THEN
        RAISE EXCEPTION 'dental_auth_definer must exist as NOLOGIN BYPASSRLS';
    END IF;
END
$$;

-- The application cannot forge a tenant by changing a custom GUC: every tenant/role
-- pair must carry an HMAC-SHA256 signature verified against a key inaccessible to dental_app.
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM public."DentalRlsSecrets"
        WHERE "Id" = 1 AND octet_length("Secret") = 32
    ) THEN
        RAISE EXCEPTION 'DentalRlsSecrets must contain one 256-bit key before enabling RLS';
    END IF;
END
$$;

CREATE OR REPLACE FUNCTION public.dental_context_is_valid()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
    SELECT coalesce(
        nullif(pg_catalog.current_setting('app.clinic_id', true), '') IS NOT NULL
        AND nullif(pg_catalog.current_setting('app.actor_role', true), '') IS NOT NULL
        AND pg_catalog.current_setting('app.clinic_signature', true) ~ '^[0-9a-fA-F]{64}$'
        AND public.hmac(
            pg_catalog.convert_to(
                pg_catalog.current_setting('app.clinic_id', true) || '|' ||
                pg_catalog.current_setting('app.actor_role', true),
                'UTF8'
            ),
            (SELECT s."Secret" FROM public."DentalRlsSecrets" AS s WHERE s."Id" = 1),
            'sha256'
        ) = pg_catalog.decode(pg_catalog.current_setting('app.clinic_signature', true), 'hex'),
        false
    )
$$;

CREATE OR REPLACE FUNCTION public.dental_rls_secret_is_configured()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public."DentalRlsSecrets"
        WHERE "Id" = 1 AND octet_length("Secret") = 32
    )
$$;

CREATE OR REPLACE FUNCTION public.dental_current_clinic_id()
RETURNS uuid
LANGUAGE sql
STABLE
SET search_path = pg_catalog, public
AS $$
    SELECT CASE
        WHEN public.dental_context_is_valid()
        THEN nullif(pg_catalog.current_setting('app.clinic_id', true), '')::uuid
        ELSE NULL::uuid
    END
$$;

CREATE OR REPLACE FUNCTION public.dental_is_platform_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SET search_path = pg_catalog, public
AS $$
    SELECT public.dental_context_is_valid()
       AND pg_catalog.current_setting('app.actor_role', true) = 'platform_admin'
       AND pg_catalog.current_setting('app.clinic_id', true) =
           '00000000-0000-0000-0000-000000000000'
$$;

-- These three SECURITY DEFINER functions are the only deliberate cross-tenant
-- entry points. They return login material plus the matching clinic status for one exact
-- email, platform identity for one exact email, or grouped counts only.
CREATE OR REPLACE FUNCTION public.dental_lookup_staff_for_login(p_email text)
RETURNS TABLE (
    "Id" uuid,
    "ClinicId" uuid,
    "EmailNormalized" text,
    "PasswordHash" text,
    "Role" text,
    "Active" boolean,
    "ClinicStatus" text
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $staff_lookup$
    SELECT s."Id", s."ClinicId", s."EmailNormalized", s."PasswordHash", s."Role", s."Active", c."Status"
    FROM public."Staff" AS s
    JOIN public."Clinics" AS c ON c."Id" = s."ClinicId"
    WHERE s."EmailNormalized" = p_email
    LIMIT 1
$staff_lookup$;

CREATE OR REPLACE FUNCTION public.dental_lookup_platform_admin_for_login(p_email text)
RETURNS TABLE (
    "Id" uuid,
    "DisplayName" text,
    "EmailNormalized" text,
    "PasswordHash" text,
    "Active" boolean
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
    SELECT a."Id", a."DisplayName", a."EmailNormalized", a."PasswordHash", a."Active"
    FROM public."PlatformAdmins" AS a
    WHERE a."EmailNormalized" = p_email
    LIMIT 1
$$;

CREATE OR REPLACE FUNCTION public.dental_platform_clinic_staff_counts()
RETURNS TABLE (clinic_id uuid, active_staff_count bigint)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
    SELECT s."ClinicId", count(*)::bigint
    FROM public."Staff" AS s
    WHERE s."Active" AND public.dental_is_platform_admin()
    GROUP BY s."ClinicId"
$$;

-- The definer can read only the columns required by these functions.
REVOKE ALL ON TABLE public."DentalRlsSecrets" FROM PUBLIC, dental_app;
GRANT SELECT ON TABLE public."DentalRlsSecrets" TO dental_auth_definer;
GRANT USAGE ON SCHEMA public TO dental_app, dental_auth_definer;
GRANT SELECT ("Id", "ClinicId", "EmailNormalized", "PasswordHash", "Role", "Active")
    ON public."Staff" TO dental_auth_definer;
GRANT SELECT ("Id", "Status") ON public."Clinics" TO dental_auth_definer;
GRANT SELECT ("Id", "DisplayName", "EmailNormalized", "PasswordHash", "Active")
    ON public."PlatformAdmins" TO dental_auth_definer;

GRANT CREATE ON SCHEMA public TO dental_auth_definer;
ALTER FUNCTION public.dental_context_is_valid() OWNER TO dental_auth_definer;
ALTER FUNCTION public.dental_rls_secret_is_configured() OWNER TO dental_auth_definer;
ALTER FUNCTION public.dental_lookup_staff_for_login(text) OWNER TO dental_auth_definer;
ALTER FUNCTION public.dental_lookup_platform_admin_for_login(text) OWNER TO dental_auth_definer;
ALTER FUNCTION public.dental_platform_clinic_staff_counts() OWNER TO dental_auth_definer;
REVOKE CREATE ON SCHEMA public FROM dental_auth_definer;

REVOKE ALL ON FUNCTION public.dental_context_is_valid() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.dental_rls_secret_is_configured() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.dental_current_clinic_id() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.dental_is_platform_admin() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.dental_lookup_staff_for_login(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.dental_lookup_platform_admin_for_login(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.dental_platform_clinic_staff_counts() FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.dental_context_is_valid() TO dental_app, dental_migrator, dental_auth_definer;
GRANT EXECUTE ON FUNCTION public.dental_rls_secret_is_configured() TO dental_app, dental_migrator, dental_auth_definer;
GRANT EXECUTE ON FUNCTION public.dental_current_clinic_id() TO dental_app, dental_migrator;
GRANT EXECUTE ON FUNCTION public.dental_is_platform_admin() TO dental_app, dental_migrator, dental_auth_definer;
GRANT EXECUTE ON FUNCTION public.dental_lookup_staff_for_login(text) TO dental_app, dental_migrator;
GRANT EXECUTE ON FUNCTION public.dental_lookup_platform_admin_for_login(text) TO dental_app, dental_migrator;
GRANT EXECUTE ON FUNCTION public.dental_platform_clinic_staff_counts() TO dental_app, dental_migrator;

-- Composite unique keys make tenant ownership part of every important relationship.
-- UUID primary keys remain unchanged.
CREATE UNIQUE INDEX IF NOT EXISTS "UX_Staff_ClinicId_Id"
    ON public."Staff" ("ClinicId", "Id");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_Patients_ClinicId_Id"
    ON public."Patients" ("ClinicId", "Id");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_DentalChairs_ClinicId_Id"
    ON public."DentalChairs" ("ClinicId", "Id");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_Invoices_ClinicId_Id"
    ON public."Invoices" ("ClinicId", "Id");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_Appointments_ClinicId_Id"
    ON public."Appointments" ("ClinicId", "Id");

-- Every clinic-owned row must reference an existing clinic. Composite references
-- prevent a row in clinic A from pointing at a patient, employee, chair or invoice in B.
DO $$
DECLARE
    item record;
BEGIN
    FOR item IN
        SELECT * FROM (VALUES
            ('Staff', 'FK_Staff_Clinics_ClinicId', 'FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id")'),
            ('Patients', 'FK_Patients_Clinics_ClinicId', 'FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id")'),
            ('Visits', 'FK_Visits_Clinics_ClinicId', 'FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id")'),
            ('DentalChairs', 'FK_DentalChairs_Clinics_ClinicId', 'FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id")'),
            ('Appointments', 'FK_Appointments_Clinics_ClinicId', 'FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id")'),
            ('AppointmentWaitlist', 'FK_AppointmentWaitlist_Clinics_ClinicId', 'FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id")'),
            ('Invoices', 'FK_Invoices_Clinics_ClinicId', 'FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id")'),
            ('Payments', 'FK_Payments_Clinics_ClinicId', 'FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id")'),
            ('Audit', 'FK_Audit_Clinics_ClinicId', 'FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id")'),
            ('MedicalAlerts', 'FK_MedicalAlerts_Clinics_ClinicId', 'FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id")'),
            ('ToothFindings', 'FK_ToothFindings_Clinics_ClinicId', 'FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id")'),
            ('TreatmentPlanItems', 'FK_TreatmentPlanItems_Clinics_ClinicId', 'FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id")'),
            ('LabCases', 'FK_LabCases_Clinics_ClinicId', 'FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id")'),
            ('SyntheticPatientImages', 'FK_SyntheticPatientImages_Clinics_ClinicId', 'FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id")'),
            ('Visits', 'FK_Visits_Patients_ClinicId_PatientId', 'FOREIGN KEY ("ClinicId", "PatientId") REFERENCES public."Patients" ("ClinicId", "Id")'),
            ('Visits', 'FK_Visits_Staff_ClinicId_DentistId', 'FOREIGN KEY ("ClinicId", "DentistId") REFERENCES public."Staff" ("ClinicId", "Id")'),
            ('Appointments', 'FK_Appointments_Patients_ClinicId_PatientId', 'FOREIGN KEY ("ClinicId", "PatientId") REFERENCES public."Patients" ("ClinicId", "Id")'),
            ('AppointmentWaitlist', 'FK_AppointmentWaitlist_Patients_ClinicId_PatientId', 'FOREIGN KEY ("ClinicId", "PatientId") REFERENCES public."Patients" ("ClinicId", "Id")'),
            ('AppointmentWaitlist', 'FK_AppointmentWaitlist_Staff_ClinicId_DentistId', 'FOREIGN KEY ("ClinicId", "DentistId") REFERENCES public."Staff" ("ClinicId", "Id")'),
            ('AppointmentWaitlist', 'FK_AppointmentWaitlist_Appointments_ClinicId_BookedAppointmentId', 'FOREIGN KEY ("ClinicId", "BookedAppointmentId") REFERENCES public."Appointments" ("ClinicId", "Id")'),
            ('Appointments', 'FK_Appointments_Staff_ClinicId_DentistId', 'FOREIGN KEY ("ClinicId", "DentistId") REFERENCES public."Staff" ("ClinicId", "Id")'),
            ('Appointments', 'FK_Appointments_DentalChairs_ClinicId_ChairId', 'FOREIGN KEY ("ClinicId", "ChairId") REFERENCES public."DentalChairs" ("ClinicId", "Id")'),
            ('Invoices', 'FK_Invoices_Patients_ClinicId_PatientId', 'FOREIGN KEY ("ClinicId", "PatientId") REFERENCES public."Patients" ("ClinicId", "Id")'),
            ('Payments', 'FK_Payments_Invoices_ClinicId_InvoiceId', 'FOREIGN KEY ("ClinicId", "InvoiceId") REFERENCES public."Invoices" ("ClinicId", "Id")'),
            ('Audit', 'FK_Audit_Staff_ClinicId_ActorId', 'FOREIGN KEY ("ClinicId", "ActorId") REFERENCES public."Staff" ("ClinicId", "Id")'),
            ('MedicalAlerts', 'FK_MedicalAlerts_Patients_ClinicId_PatientId', 'FOREIGN KEY ("ClinicId", "PatientId") REFERENCES public."Patients" ("ClinicId", "Id")'),
            ('MedicalAlerts', 'FK_MedicalAlerts_Staff_ClinicId_AuthorId', 'FOREIGN KEY ("ClinicId", "AuthorId") REFERENCES public."Staff" ("ClinicId", "Id")'),
            ('ToothFindings', 'FK_ToothFindings_Patients_ClinicId_PatientId', 'FOREIGN KEY ("ClinicId", "PatientId") REFERENCES public."Patients" ("ClinicId", "Id")'),
            ('ToothFindings', 'FK_ToothFindings_Staff_ClinicId_AuthorId', 'FOREIGN KEY ("ClinicId", "AuthorId") REFERENCES public."Staff" ("ClinicId", "Id")'),
            ('TreatmentPlanItems', 'FK_TreatmentPlanItems_Patients_ClinicId_PatientId', 'FOREIGN KEY ("ClinicId", "PatientId") REFERENCES public."Patients" ("ClinicId", "Id")'),
            ('TreatmentPlanItems', 'FK_TreatmentPlanItems_Staff_ClinicId_AuthorId', 'FOREIGN KEY ("ClinicId", "AuthorId") REFERENCES public."Staff" ("ClinicId", "Id")'),
            ('LabCases', 'FK_LabCases_Patients_ClinicId_PatientId', 'FOREIGN KEY ("ClinicId", "PatientId") REFERENCES public."Patients" ("ClinicId", "Id")'),
            ('LabCases', 'FK_LabCases_Staff_ClinicId_AuthorId', 'FOREIGN KEY ("ClinicId", "AuthorId") REFERENCES public."Staff" ("ClinicId", "Id")'),
            ('SyntheticPatientImages', 'FK_SyntheticPatientImages_Patients_ClinicId_PatientId', 'FOREIGN KEY ("ClinicId", "PatientId") REFERENCES public."Patients" ("ClinicId", "Id")'),
            ('SyntheticPatientImages', 'FK_SyntheticPatientImages_Staff_ClinicId_AuthorId', 'FOREIGN KEY ("ClinicId", "AuthorId") REFERENCES public."Staff" ("ClinicId", "Id")'),
            ('PlatformAuditEvents', 'FK_PlatformAuditEvents_Clinics_ClinicId', 'FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id")')
        ) AS constraints_to_add(table_name, constraint_name, definition)
    LOOP
        IF NOT EXISTS (
            SELECT 1 FROM pg_constraint
            WHERE conrelid = to_regclass(format('public.%I', item.table_name))
              AND conname = item.constraint_name
        ) THEN
            EXECUTE format(
                'ALTER TABLE public.%I ADD CONSTRAINT %I %s NOT VALID',
                item.table_name, item.constraint_name, item.definition);
        END IF;
    END LOOP;
END
$$;

DO $$
DECLARE
    item record;
BEGIN
    FOR item IN
        SELECT * FROM (VALUES
            ('Staff', 'FK_Staff_Clinics_ClinicId'),
            ('Patients', 'FK_Patients_Clinics_ClinicId'),
            ('Visits', 'FK_Visits_Clinics_ClinicId'),
            ('DentalChairs', 'FK_DentalChairs_Clinics_ClinicId'),
            ('Appointments', 'FK_Appointments_Clinics_ClinicId'),
            ('AppointmentWaitlist', 'FK_AppointmentWaitlist_Clinics_ClinicId'),
            ('Invoices', 'FK_Invoices_Clinics_ClinicId'),
            ('Payments', 'FK_Payments_Clinics_ClinicId'),
            ('Audit', 'FK_Audit_Clinics_ClinicId'),
            ('MedicalAlerts', 'FK_MedicalAlerts_Clinics_ClinicId'),
            ('ToothFindings', 'FK_ToothFindings_Clinics_ClinicId'),
            ('TreatmentPlanItems', 'FK_TreatmentPlanItems_Clinics_ClinicId'),
            ('LabCases', 'FK_LabCases_Clinics_ClinicId'),
            ('SyntheticPatientImages', 'FK_SyntheticPatientImages_Clinics_ClinicId'),
            ('Visits', 'FK_Visits_Patients_ClinicId_PatientId'),
            ('Visits', 'FK_Visits_Staff_ClinicId_DentistId'),
            ('Appointments', 'FK_Appointments_Patients_ClinicId_PatientId'),
            ('AppointmentWaitlist', 'FK_AppointmentWaitlist_Patients_ClinicId_PatientId'),
            ('AppointmentWaitlist', 'FK_AppointmentWaitlist_Staff_ClinicId_DentistId'),
            ('AppointmentWaitlist', 'FK_AppointmentWaitlist_Appointments_ClinicId_BookedAppointmentId'),
            ('Appointments', 'FK_Appointments_Staff_ClinicId_DentistId'),
            ('Appointments', 'FK_Appointments_DentalChairs_ClinicId_ChairId'),
            ('Invoices', 'FK_Invoices_Patients_ClinicId_PatientId'),
            ('Payments', 'FK_Payments_Invoices_ClinicId_InvoiceId'),
            ('Audit', 'FK_Audit_Staff_ClinicId_ActorId'),
            ('MedicalAlerts', 'FK_MedicalAlerts_Patients_ClinicId_PatientId'),
            ('MedicalAlerts', 'FK_MedicalAlerts_Staff_ClinicId_AuthorId'),
            ('ToothFindings', 'FK_ToothFindings_Patients_ClinicId_PatientId'),
            ('ToothFindings', 'FK_ToothFindings_Staff_ClinicId_AuthorId'),
            ('TreatmentPlanItems', 'FK_TreatmentPlanItems_Patients_ClinicId_PatientId'),
            ('TreatmentPlanItems', 'FK_TreatmentPlanItems_Staff_ClinicId_AuthorId'),
            ('LabCases', 'FK_LabCases_Patients_ClinicId_PatientId'),
            ('LabCases', 'FK_LabCases_Staff_ClinicId_AuthorId'),
            ('SyntheticPatientImages', 'FK_SyntheticPatientImages_Patients_ClinicId_PatientId'),
            ('SyntheticPatientImages', 'FK_SyntheticPatientImages_Staff_ClinicId_AuthorId'),
            ('PlatformAuditEvents', 'FK_PlatformAuditEvents_Clinics_ClinicId')
        ) AS constraints_to_validate(table_name, constraint_name)
    LOOP
        EXECUTE format('ALTER TABLE public.%I VALIDATE CONSTRAINT %I',
                       item.table_name, item.constraint_name);
    END LOOP;
END
$$;

-- All tenant-owned relations are protected, including the shared clinic directory
-- and platform identity/audit tables. FORCE also subjects table owners to policies.
DO $$
DECLARE
    table_name text;
BEGIN
    FOREACH table_name IN ARRAY ARRAY[
        'Staff', 'Patients', 'Visits', 'DentalChairs', 'Appointments', 'AppointmentWaitlist', 'Invoices',
        'Payments', 'Audit', 'MedicalAlerts', 'ToothFindings', 'TreatmentPlanItems',
        'LabCases', 'SyntheticPatientImages'
    ]
    LOOP
        IF to_regclass(format('public.%I', table_name)) IS NULL THEN
            RAISE EXCEPTION 'Required tenant table public.% is missing', table_name;
        END IF;
        EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', table_name);
        EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', table_name);
        EXECUTE format('DROP POLICY IF EXISTS clinic_isolation ON public.%I', table_name);
        EXECUTE format('DROP POLICY IF EXISTS clinic_isolation_floor ON public.%I', table_name);
        EXECUTE format(
            'CREATE POLICY clinic_isolation ON public.%I AS PERMISSIVE FOR ALL TO dental_app, dental_migrator ' ||
            'USING ("ClinicId" = (SELECT public.dental_current_clinic_id())) ' ||
            'WITH CHECK ("ClinicId" = (SELECT public.dental_current_clinic_id()))',
            table_name);
        EXECUTE format(
            'CREATE POLICY clinic_isolation_floor ON public.%I AS RESTRICTIVE FOR ALL TO PUBLIC ' ||
            'USING ("ClinicId" = (SELECT public.dental_current_clinic_id())) ' ||
            'WITH CHECK ("ClinicId" = (SELECT public.dental_current_clinic_id()))',
            table_name);
    END LOOP;
END
$$;

ALTER TABLE public."Clinics" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."Clinics" FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS clinic_directory_isolation ON public."Clinics";
DROP POLICY IF EXISTS clinic_directory_floor ON public."Clinics";
CREATE POLICY clinic_directory_isolation ON public."Clinics"
    AS PERMISSIVE FOR ALL TO dental_app, dental_migrator
    USING (
        "Id" = (SELECT public.dental_current_clinic_id())
        OR (SELECT public.dental_is_platform_admin())
    )
    WITH CHECK ((SELECT public.dental_is_platform_admin()));
CREATE POLICY clinic_directory_floor ON public."Clinics"
    AS RESTRICTIVE FOR ALL TO PUBLIC
    USING (
        "Id" = (SELECT public.dental_current_clinic_id())
        OR (SELECT public.dental_is_platform_admin())
    )
    WITH CHECK ((SELECT public.dental_is_platform_admin()));

ALTER TABLE public."PlatformAdmins" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."PlatformAdmins" FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS platform_admin_isolation ON public."PlatformAdmins";
DROP POLICY IF EXISTS platform_admin_floor ON public."PlatformAdmins";
CREATE POLICY platform_admin_isolation ON public."PlatformAdmins"
    AS PERMISSIVE FOR ALL TO dental_app, dental_migrator
    USING ((SELECT public.dental_is_platform_admin()))
    WITH CHECK ((SELECT public.dental_is_platform_admin()));
CREATE POLICY platform_admin_floor ON public."PlatformAdmins"
    AS RESTRICTIVE FOR ALL TO PUBLIC
    USING ((SELECT public.dental_is_platform_admin()))
    WITH CHECK ((SELECT public.dental_is_platform_admin()));

ALTER TABLE public."PlatformAuditEvents" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."PlatformAuditEvents" FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS platform_admin_isolation ON public."PlatformAuditEvents";
DROP POLICY IF EXISTS platform_admin_floor ON public."PlatformAuditEvents";
CREATE POLICY platform_admin_isolation ON public."PlatformAuditEvents"
    AS PERMISSIVE FOR ALL TO dental_app, dental_migrator
    USING ((SELECT public.dental_is_platform_admin()))
    WITH CHECK ((SELECT public.dental_is_platform_admin()));
CREATE POLICY platform_admin_floor ON public."PlatformAuditEvents"
    AS RESTRICTIVE FOR ALL TO PUBLIC
    USING ((SELECT public.dental_is_platform_admin()))
    WITH CHECK ((SELECT public.dental_is_platform_admin()));

-- Least privilege. The API can mutate clinic-owned rows only through their RLS
-- policy; it cannot create objects, own tables, or directly enumerate Staff globally.
GRANT SELECT, INSERT, UPDATE, DELETE ON
    public."Staff", public."Patients", public."Visits", public."DentalChairs",
    public."Appointments", public."AppointmentWaitlist", public."Invoices", public."Payments", public."Audit",
    public."MedicalAlerts", public."ToothFindings", public."TreatmentPlanItems",
    public."LabCases", public."SyntheticPatientImages"
TO dental_app;

GRANT SELECT ON public."Clinics", public."PlatformAdmins" TO dental_app;
GRANT UPDATE ("Status", "SuspendedAt", "SuspensionReason", "Version")
    ON public."Clinics" TO dental_app;
GRANT SELECT, INSERT ON public."PlatformAuditEvents" TO dental_app;

COMMIT;
