using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable
namespace Dental.Api.Migrations;

[DbContext(typeof(DentalDb))]
[Migration("20261122140100_EnableIsolation")]
public sealed class EnableIsolation : Migration
{
    protected override void Up(MigrationBuilder migrationBuilder)
    {
        // Frozen from infra/migrations/20261121_postgres_rls_tenant_isolation.sql
        migrationBuilder.Sql("""
-- PostgreSQL RLS hardening for Dental Clinics MR.
-- Apply as dental_migrator after the reviewed role bootstrap and after the EF/Development
-- schema exists. This is additive: existing ClinicId UUID columns and table names remain.
-- If legacy rows violate the new composite references, VALIDATE CONSTRAINT fails and the
-- transaction rolls back; repair the data under an approved maintenance window first.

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

ALTER FUNCTION public.dental_context_is_valid() OWNER TO dental_auth_definer;
ALTER FUNCTION public.dental_rls_secret_is_configured() OWNER TO dental_auth_definer;
ALTER FUNCTION public.dental_lookup_staff_for_login(text) OWNER TO dental_auth_definer;
ALTER FUNCTION public.dental_lookup_platform_admin_for_login(text) OWNER TO dental_auth_definer;
ALTER FUNCTION public.dental_platform_clinic_staff_counts() OWNER TO dental_auth_definer;
REVOKE CREATE ON SCHEMA public FROM dental_auth_definer;
-- ALTER OWNER rewrites the old owner's ACL entry. Grant its reviewed execution
-- rights explicitly as the new NOLOGIN owner; membership grants SET, never INHERIT.
SET LOCAL ROLE dental_auth_definer;
GRANT EXECUTE ON FUNCTION public.dental_context_is_valid(),
    public.dental_rls_secret_is_configured(),
    public.dental_lookup_staff_for_login(text),
    public.dental_lookup_platform_admin_for_login(text),
    public.dental_platform_clinic_staff_counts()
TO dental_migrator;
RESET ROLE;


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
        'Staff', 'Patients', 'Visits', 'DentalChairs', 'Appointments', 'Invoices',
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
    public."Appointments", public."Invoices", public."Payments", public."Audit",
    public."MedicalAlerts", public."ToothFindings", public."TreatmentPlanItems",
    public."LabCases", public."SyntheticPatientImages"
TO dental_app;

GRANT SELECT ON public."Clinics", public."PlatformAdmins" TO dental_app;
GRANT UPDATE ("Status", "SuspendedAt", "SuspensionReason", "Version")
    ON public."Clinics" TO dental_app;
GRANT SELECT, INSERT ON public."PlatformAuditEvents" TO dental_app;

""");

        // Frozen from infra/migrations/20261122_platform_subscription_rls.sql
        migrationBuilder.Sql("""
-- RLS integration for the platform plan catalogue and clinic subscription history.
-- Apply after 20261122_platform_subscription_management.sql and
-- 20261121_postgres_rls_tenant_isolation.sql, as dental_migrator.
-- Uses the same two-policy model as the core RLS migration:
--   PERMISSIVE: dental_app + trusted dental_migrator
--   RESTRICTIVE: PUBLIC floor
-- Platform subscription records are platform-only. Staff remains clinic-readable;
-- platform admins may INSERT a first owner but may not read/update/delete Staff rows.

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $$
BEGIN
    IF current_user <> 'dental_migrator' THEN
        RAISE EXCEPTION 'Run this migration as dental_migrator, not %', current_user;
    END IF;
    IF to_regclass('public."SubscriptionPlans"') IS NULL
       OR to_regclass('public."ClinicSubscriptions"') IS NULL THEN
        RAISE EXCEPTION 'Apply the platform subscription schema migration before this RLS migration';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pg_roles
        WHERE rolname = 'dental_auth_definer' AND rolbypassrls AND NOT rolcanlogin
    ) THEN
        RAISE EXCEPTION 'dental_auth_definer must be NOLOGIN BYPASSRLS';
    END IF;
END
$$;

-- Narrow duplicate-email check for platform clinic provisioning. Unlike the login
-- lookup function, this returns no identity or credential fields and only succeeds
-- inside a valid signed platform-admin context.
GRANT CREATE ON SCHEMA public TO dental_auth_definer;

CREATE OR REPLACE FUNCTION public.dental_staff_email_exists(p_email text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
    SELECT public.dental_is_platform_admin()
       AND EXISTS (
           SELECT 1 FROM public."Staff" AS s
           WHERE s."EmailNormalized" = p_email
       )
$$;

REVOKE ALL ON FUNCTION public.dental_staff_email_exists(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.dental_staff_email_exists(text) TO dental_app, dental_migrator;
ALTER FUNCTION public.dental_staff_email_exists(text) OWNER TO dental_auth_definer;

-- A platform context may create only the first owner of a newly-created clinic.
-- The target clinic ID is transaction-local; the function also verifies the signed
-- platform context and checks for any existing Staff row using the definer's narrow
-- ClinicId SELECT privilege. It returns no Staff data.
CREATE OR REPLACE FUNCTION public.dental_is_first_owner_provisioning(p_clinic_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
    SELECT public.dental_is_platform_admin()
       AND pg_catalog.current_setting('app.provisioning_clinic_id', true) = p_clinic_id::text
       AND NOT EXISTS (
           SELECT 1 FROM public."Staff" AS s
           WHERE s."ClinicId" = p_clinic_id
       )
$$;

REVOKE ALL ON FUNCTION public.dental_is_first_owner_provisioning(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.dental_is_first_owner_provisioning(uuid) TO dental_app, dental_migrator;
ALTER FUNCTION public.dental_is_first_owner_provisioning(uuid) OWNER TO dental_auth_definer;
REVOKE CREATE ON SCHEMA public FROM dental_auth_definer;
SET LOCAL ROLE dental_auth_definer;
GRANT EXECUTE ON FUNCTION public.dental_staff_email_exists(text),
    public.dental_is_first_owner_provisioning(uuid) TO dental_migrator;
RESET ROLE;


-- The platform control plane can insert a clinic directory row. RLS still requires
-- a valid signed platform-admin context; clinic users cannot create directory rows.
GRANT INSERT ON public."Clinics" TO dental_app;
GRANT UPDATE ("MaxUsers") ON public."Clinics" TO dental_app;

-- Platform catalogue and subscription history are platform-only.
ALTER TABLE public."SubscriptionPlans" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."SubscriptionPlans" FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS platform_admin_isolation ON public."SubscriptionPlans";
DROP POLICY IF EXISTS platform_admin_floor ON public."SubscriptionPlans";
CREATE POLICY platform_admin_isolation ON public."SubscriptionPlans"
    AS PERMISSIVE FOR ALL TO dental_app, dental_migrator
    USING ((SELECT public.dental_is_platform_admin()))
    WITH CHECK ((SELECT public.dental_is_platform_admin()));
CREATE POLICY platform_admin_floor ON public."SubscriptionPlans"
    AS RESTRICTIVE FOR ALL TO PUBLIC
    USING ((SELECT public.dental_is_platform_admin()))
    WITH CHECK ((SELECT public.dental_is_platform_admin()));

ALTER TABLE public."ClinicSubscriptions" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."ClinicSubscriptions" FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS platform_admin_isolation ON public."ClinicSubscriptions";
DROP POLICY IF EXISTS platform_admin_floor ON public."ClinicSubscriptions";
CREATE POLICY platform_admin_isolation ON public."ClinicSubscriptions"
    AS PERMISSIVE FOR ALL TO dental_app, dental_migrator
    USING ((SELECT public.dental_is_platform_admin()))
    WITH CHECK ((SELECT public.dental_is_platform_admin()));
CREATE POLICY platform_admin_floor ON public."ClinicSubscriptions"
    AS RESTRICTIVE FOR ALL TO PUBLIC
    USING ((SELECT public.dental_is_platform_admin()))
    WITH CHECK ((SELECT public.dental_is_platform_admin()));

REVOKE ALL ON TABLE public."SubscriptionPlans", public."ClinicSubscriptions" FROM PUBLIC;
GRANT SELECT, INSERT, UPDATE ON public."SubscriptionPlans" TO dental_app;
GRANT SELECT, INSERT, UPDATE ON public."ClinicSubscriptions" TO dental_app;

-- Staff SELECT/UPDATE/DELETE stays clinic-scoped in USING. The WITH CHECK exception
-- allows only INSERTs carrying a valid signed platform context for clinic creation.
DROP POLICY IF EXISTS clinic_isolation ON public."Staff";
DROP POLICY IF EXISTS clinic_isolation_floor ON public."Staff";
CREATE POLICY clinic_isolation ON public."Staff"
    AS PERMISSIVE FOR ALL TO dental_app, dental_migrator
    USING ("ClinicId" = (SELECT public.dental_current_clinic_id()))
    WITH CHECK (
        "ClinicId" = (SELECT public.dental_current_clinic_id())
        OR (
            "Role" = 'owner'
            AND (SELECT public.dental_is_platform_admin())
            AND (SELECT public.dental_is_first_owner_provisioning("ClinicId"))
        )
    );
CREATE POLICY clinic_isolation_floor ON public."Staff"
    AS RESTRICTIVE FOR ALL TO PUBLIC
    USING ("ClinicId" = (SELECT public.dental_current_clinic_id()))
    WITH CHECK (
        "ClinicId" = (SELECT public.dental_current_clinic_id())
        OR (
            "Role" = 'owner'
            AND (SELECT public.dental_is_platform_admin())
            AND (SELECT public.dental_is_first_owner_provisioning("ClinicId"))
        )
    );

""");

        // Frozen from infra/migrations/20261122_powersync_device_security.sql
        migrationBuilder.Sql("""
-- Device registry and idempotency receipt isolation for the clinical sync foundation.
-- Apply after 20261121_postgres_rls_tenant_isolation.sql as dental_migrator.
-- Device proof secrets are stored only as AES-256-GCM ciphertext; no plaintext key column exists.

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '180s';

DO $$
BEGIN
    IF current_user <> 'dental_migrator' THEN
        RAISE EXCEPTION 'Run this migration as dental_migrator, not %', current_user;
    END IF;
END
$$;

CREATE TABLE IF NOT EXISTS public."TrustedDevices" (
    "Id" uuid NOT NULL,
    "ClinicId" uuid NOT NULL,
    "UserId" uuid NOT NULL,
    "DeviceId" uuid NOT NULL,
    "DeviceName" character varying(100) NOT NULL,
    "SecretKeyVersion" character varying(16) NOT NULL,
    "SecretNonce" bytea NOT NULL,
    "SecretCiphertext" bytea NOT NULL,
    "SecretTag" bytea NOT NULL,
    "Active" boolean NOT NULL,
    "Version" integer NOT NULL,
    "LastLeaseIssuedAtUnixSeconds" bigint NOT NULL,
    "CreatedAt" timestamp with time zone NOT NULL,
    "LastSeenAt" timestamp with time zone NOT NULL,
    "RevokedAt" timestamp with time zone NULL,
    CONSTRAINT "PK_TrustedDevices" PRIMARY KEY ("Id")
);

CREATE TABLE IF NOT EXISTS public."SyncOperationReceipts" (
    "Id" uuid NOT NULL,
    "ClinicId" uuid NOT NULL,
    "DeviceId" uuid NOT NULL,
    "ClientId" uuid NOT NULL,
    "ClientOperationId" integer NOT NULL,
    "PayloadSha256" character varying(64) NOT NULL,
    "CreatedAt" timestamp with time zone NOT NULL,
    CONSTRAINT "PK_SyncOperationReceipts" PRIMARY KEY ("Id")
);

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."TrustedDevices"'::regclass AND conname = 'CK_TrustedDevices_DeviceId') THEN
        ALTER TABLE public."TrustedDevices" ADD CONSTRAINT "CK_TrustedDevices_DeviceId"
            CHECK ("DeviceId" <> '00000000-0000-0000-0000-000000000000'::uuid) NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."TrustedDevices"'::regclass AND conname = 'CK_TrustedDevices_DeviceName') THEN
        ALTER TABLE public."TrustedDevices" ADD CONSTRAINT "CK_TrustedDevices_DeviceName"
            CHECK (char_length(btrim("DeviceName")) BETWEEN 1 AND 100) NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."TrustedDevices"'::regclass AND conname = 'CK_TrustedDevices_SecretKeyVersion') THEN
        ALTER TABLE public."TrustedDevices" ADD CONSTRAINT "CK_TrustedDevices_SecretKeyVersion"
            CHECK ("SecretKeyVersion" ~ '^v[1-9][0-9]{0,14}$') NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."TrustedDevices"'::regclass AND conname = 'CK_TrustedDevices_SecretEnvelope') THEN
        ALTER TABLE public."TrustedDevices" ADD CONSTRAINT "CK_TrustedDevices_SecretEnvelope"
            CHECK (octet_length("SecretNonce") = 12
               AND octet_length("SecretCiphertext") = 32
               AND octet_length("SecretTag") = 16) NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."TrustedDevices"'::regclass AND conname = 'CK_TrustedDevices_Version') THEN
        ALTER TABLE public."TrustedDevices" ADD CONSTRAINT "CK_TrustedDevices_Version"
            CHECK ("Version" >= 1 AND "LastLeaseIssuedAtUnixSeconds" >= 0) NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."TrustedDevices"'::regclass AND conname = 'CK_TrustedDevices_ActiveRevocation') THEN
        ALTER TABLE public."TrustedDevices" ADD CONSTRAINT "CK_TrustedDevices_ActiveRevocation"
            CHECK (("Active" AND "RevokedAt" IS NULL) OR (NOT "Active" AND "RevokedAt" IS NOT NULL)) NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."SyncOperationReceipts"'::regclass AND conname = 'CK_SyncOperationReceipts_OperationId') THEN
        ALTER TABLE public."SyncOperationReceipts" ADD CONSTRAINT "CK_SyncOperationReceipts_OperationId"
            CHECK ("ClientOperationId" > 0) NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."SyncOperationReceipts"'::regclass AND conname = 'CK_SyncOperationReceipts_PayloadSha256') THEN
        ALTER TABLE public."SyncOperationReceipts" ADD CONSTRAINT "CK_SyncOperationReceipts_PayloadSha256"
            CHECK ("PayloadSha256" ~ '^[0-9A-F]{64}$') NOT VALID;
    END IF;
END
$$;

ALTER TABLE public."TrustedDevices" VALIDATE CONSTRAINT "CK_TrustedDevices_DeviceId";
ALTER TABLE public."TrustedDevices" VALIDATE CONSTRAINT "CK_TrustedDevices_DeviceName";
ALTER TABLE public."TrustedDevices" VALIDATE CONSTRAINT "CK_TrustedDevices_SecretKeyVersion";
ALTER TABLE public."TrustedDevices" VALIDATE CONSTRAINT "CK_TrustedDevices_SecretEnvelope";
ALTER TABLE public."TrustedDevices" VALIDATE CONSTRAINT "CK_TrustedDevices_Version";
ALTER TABLE public."TrustedDevices" VALIDATE CONSTRAINT "CK_TrustedDevices_ActiveRevocation";
ALTER TABLE public."SyncOperationReceipts" VALIDATE CONSTRAINT "CK_SyncOperationReceipts_OperationId";
ALTER TABLE public."SyncOperationReceipts" VALIDATE CONSTRAINT "CK_SyncOperationReceipts_PayloadSha256";

CREATE UNIQUE INDEX IF NOT EXISTS "UX_TrustedDevices_ClinicId_DeviceId"
    ON public."TrustedDevices" ("ClinicId", "DeviceId");
CREATE INDEX IF NOT EXISTS "IX_TrustedDevices_ClinicId_UserId_Active"
    ON public."TrustedDevices" ("ClinicId", "UserId", "Active");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_SyncOperationReceipts_Clinic_Device_Client_Operation"
    ON public."SyncOperationReceipts" ("ClinicId", "DeviceId", "ClientId", "ClientOperationId");

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."TrustedDevices"'::regclass AND conname = 'FK_TrustedDevices_Clinics_ClinicId') THEN
        ALTER TABLE public."TrustedDevices" ADD CONSTRAINT "FK_TrustedDevices_Clinics_ClinicId"
            FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id") NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."TrustedDevices"'::regclass AND conname = 'FK_TrustedDevices_Staff_ClinicId_UserId') THEN
        ALTER TABLE public."TrustedDevices" ADD CONSTRAINT "FK_TrustedDevices_Staff_ClinicId_UserId"
            FOREIGN KEY ("ClinicId", "UserId") REFERENCES public."Staff" ("ClinicId", "Id") NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."SyncOperationReceipts"'::regclass AND conname = 'FK_SyncOperationReceipts_Clinics_ClinicId') THEN
        ALTER TABLE public."SyncOperationReceipts" ADD CONSTRAINT "FK_SyncOperationReceipts_Clinics_ClinicId"
            FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id") NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."SyncOperationReceipts"'::regclass AND conname = 'FK_SyncOperationReceipts_TrustedDevices_ClinicId_DeviceId') THEN
        ALTER TABLE public."SyncOperationReceipts" ADD CONSTRAINT "FK_SyncOperationReceipts_TrustedDevices_ClinicId_DeviceId"
            FOREIGN KEY ("ClinicId", "DeviceId")
            REFERENCES public."TrustedDevices" ("ClinicId", "DeviceId") NOT VALID;
    END IF;
END
$$;

ALTER TABLE public."TrustedDevices" VALIDATE CONSTRAINT "FK_TrustedDevices_Clinics_ClinicId";
ALTER TABLE public."TrustedDevices" VALIDATE CONSTRAINT "FK_TrustedDevices_Staff_ClinicId_UserId";
ALTER TABLE public."SyncOperationReceipts" VALIDATE CONSTRAINT "FK_SyncOperationReceipts_Clinics_ClinicId";
ALTER TABLE public."SyncOperationReceipts" VALIDATE CONSTRAINT "FK_SyncOperationReceipts_TrustedDevices_ClinicId_DeviceId";

ALTER TABLE public."TrustedDevices" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."TrustedDevices" FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS clinic_isolation ON public."TrustedDevices";
DROP POLICY IF EXISTS clinic_isolation_floor ON public."TrustedDevices";
CREATE POLICY clinic_isolation ON public."TrustedDevices" AS PERMISSIVE FOR ALL TO dental_app, dental_migrator
    USING ("ClinicId" = (SELECT public.dental_current_clinic_id()))
    WITH CHECK ("ClinicId" = (SELECT public.dental_current_clinic_id()));
CREATE POLICY clinic_isolation_floor ON public."TrustedDevices" AS RESTRICTIVE FOR ALL TO PUBLIC
    USING ("ClinicId" = (SELECT public.dental_current_clinic_id()))
    WITH CHECK ("ClinicId" = (SELECT public.dental_current_clinic_id()));

ALTER TABLE public."SyncOperationReceipts" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."SyncOperationReceipts" FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS clinic_isolation ON public."SyncOperationReceipts";
DROP POLICY IF EXISTS clinic_isolation_floor ON public."SyncOperationReceipts";
CREATE POLICY clinic_isolation ON public."SyncOperationReceipts" AS PERMISSIVE FOR ALL TO dental_app, dental_migrator
    USING ("ClinicId" = (SELECT public.dental_current_clinic_id()))
    WITH CHECK ("ClinicId" = (SELECT public.dental_current_clinic_id()));
CREATE POLICY clinic_isolation_floor ON public."SyncOperationReceipts" AS RESTRICTIVE FOR ALL TO PUBLIC
    USING ("ClinicId" = (SELECT public.dental_current_clinic_id()))
    WITH CHECK ("ClinicId" = (SELECT public.dental_current_clinic_id()));

REVOKE ALL ON TABLE public."TrustedDevices", public."SyncOperationReceipts" FROM PUBLIC;
GRANT SELECT, INSERT, UPDATE ON TABLE public."TrustedDevices" TO dental_app;
GRANT SELECT, INSERT ON TABLE public."SyncOperationReceipts" TO dental_app;

""");

        // Frozen from infra/migrations/20261122_medical_files_rls.sql
        migrationBuilder.Sql("""
-- Additive metadata table for private SeaweedFS/S3 objects.
-- Apply only after 20261121_postgres_rls_tenant_isolation.sql, as dental_migrator.
-- The API role receives SELECT/INSERT only; object deletion/retention is a separate reviewed workflow.

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '180s';

DO $$
BEGIN
    IF current_user <> 'dental_migrator' THEN
        RAISE EXCEPTION 'Run this migration as dental_migrator, not %', current_user;
    END IF;
END
$$;

CREATE TABLE IF NOT EXISTS public."MedicalFiles" (
    "Id" uuid NOT NULL,
    "ClinicId" uuid NOT NULL,
    "PatientId" uuid NOT NULL,
    "UploadedById" uuid NOT NULL,
    "OperationId" uuid NOT NULL,
    "ObjectKey" character varying(200) NOT NULL,
    "OriginalFileName" character varying(180) NOT NULL,
    "ContentType" character varying(80) NOT NULL,
    "Sha256Hex" character varying(64) NOT NULL,
    "ByteLength" bigint NOT NULL,
    "CreatedAt" timestamp with time zone NOT NULL,
    CONSTRAINT "PK_MedicalFiles" PRIMARY KEY ("Id"),
    CONSTRAINT "CK_MedicalFiles_ByteLength" CHECK ("ByteLength" BETWEEN 1 AND 67108864),
    CONSTRAINT "CK_MedicalFiles_ContentType" CHECK ("ContentType" IN ('image/png', 'image/jpeg', 'application/pdf', 'application/dicom')),
    CONSTRAINT "CK_MedicalFiles_ObjectKey" CHECK ("ObjectKey" ~ '^medical-files/[0-9a-f]{32}$'),
    CONSTRAINT "CK_MedicalFiles_Sha256Hex" CHECK ("Sha256Hex" ~ '^[0-9A-F]{64}$')
);

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'CK_MedicalFiles_ByteLength') THEN
        ALTER TABLE public."MedicalFiles" ADD CONSTRAINT "CK_MedicalFiles_ByteLength" CHECK ("ByteLength" BETWEEN 1 AND 67108864) NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'CK_MedicalFiles_ContentType') THEN
        ALTER TABLE public."MedicalFiles" ADD CONSTRAINT "CK_MedicalFiles_ContentType" CHECK ("ContentType" IN ('image/png', 'image/jpeg', 'application/pdf', 'application/dicom')) NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'CK_MedicalFiles_ObjectKey') THEN
        ALTER TABLE public."MedicalFiles" ADD CONSTRAINT "CK_MedicalFiles_ObjectKey" CHECK ("ObjectKey" ~ '^medical-files/[0-9a-f]{32}$') NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'CK_MedicalFiles_Sha256Hex') THEN
        ALTER TABLE public."MedicalFiles" ADD CONSTRAINT "CK_MedicalFiles_Sha256Hex" CHECK ("Sha256Hex" ~ '^[0-9A-F]{64}$') NOT VALID;
    END IF;
END
$$;

ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "CK_MedicalFiles_ByteLength";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "CK_MedicalFiles_ContentType";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "CK_MedicalFiles_ObjectKey";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "CK_MedicalFiles_Sha256Hex";

CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ClinicId_Id" ON public."MedicalFiles" ("ClinicId", "Id");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ClinicId_OperationId" ON public."MedicalFiles" ("ClinicId", "OperationId");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ObjectKey" ON public."MedicalFiles" ("ObjectKey");
CREATE INDEX IF NOT EXISTS "IX_MedicalFiles_ClinicId_PatientId_CreatedAt" ON public."MedicalFiles" ("ClinicId", "PatientId", "CreatedAt" DESC);

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Clinics_ClinicId') THEN
        ALTER TABLE public."MedicalFiles" ADD CONSTRAINT "FK_MedicalFiles_Clinics_ClinicId" FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id") NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Patients_ClinicId_PatientId') THEN
        ALTER TABLE public."MedicalFiles" ADD CONSTRAINT "FK_MedicalFiles_Patients_ClinicId_PatientId" FOREIGN KEY ("ClinicId", "PatientId") REFERENCES public."Patients" ("ClinicId", "Id") NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Staff_ClinicId_UploadedById') THEN
        ALTER TABLE public."MedicalFiles" ADD CONSTRAINT "FK_MedicalFiles_Staff_ClinicId_UploadedById" FOREIGN KEY ("ClinicId", "UploadedById") REFERENCES public."Staff" ("ClinicId", "Id") NOT VALID;
    END IF;
END
$$;

ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Clinics_ClinicId";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Patients_ClinicId_PatientId";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Staff_ClinicId_UploadedById";

ALTER TABLE public."MedicalFiles" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."MedicalFiles" FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS clinic_isolation ON public."MedicalFiles";
DROP POLICY IF EXISTS clinic_isolation_floor ON public."MedicalFiles";
CREATE POLICY clinic_isolation ON public."MedicalFiles"
    AS PERMISSIVE FOR ALL TO dental_app, dental_migrator
    USING ("ClinicId" = (SELECT public.dental_current_clinic_id()))
    WITH CHECK ("ClinicId" = (SELECT public.dental_current_clinic_id()));
CREATE POLICY clinic_isolation_floor ON public."MedicalFiles"
    AS RESTRICTIVE FOR ALL TO PUBLIC
    USING ("ClinicId" = (SELECT public.dental_current_clinic_id()))
    WITH CHECK ("ClinicId" = (SELECT public.dental_current_clinic_id()));

REVOKE ALL ON TABLE public."MedicalFiles" FROM PUBLIC;
REVOKE UPDATE, DELETE ON TABLE public."MedicalFiles" FROM dental_app;
GRANT SELECT, INSERT ON TABLE public."MedicalFiles" TO dental_app;

""");

        // Frozen from infra/migrations/20261122_appointment_waitlist_rls.sql
        migrationBuilder.Sql("""
-- Persistent appointment waitlist with tenant-aware foreign keys and restrictive RLS.
-- Apply after 20261121_postgres_rls_tenant_isolation.sql as dental_migrator.
-- The API cannot access this relation without a valid signed clinic context.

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

""");

        // Frozen from infra/migrations/20261122_payment_refunds_rls.sql
        migrationBuilder.Sql("""
-- Payment/refund rows are append-only. Retention and reconciliation use reviewed maintenance tooling.
ALTER TABLE public."PaymentRefunds" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."PaymentRefunds" FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS clinic_isolation ON public."PaymentRefunds";
DROP POLICY IF EXISTS clinic_isolation_floor ON public."PaymentRefunds";
CREATE POLICY clinic_isolation ON public."PaymentRefunds"
    AS PERMISSIVE FOR ALL TO dental_app, dental_migrator
    USING ("ClinicId" = (SELECT public.dental_current_clinic_id()))
    WITH CHECK ("ClinicId" = (SELECT public.dental_current_clinic_id()));
CREATE POLICY clinic_isolation_floor ON public."PaymentRefunds"
    AS RESTRICTIVE FOR ALL TO PUBLIC
    USING ("ClinicId" = (SELECT public.dental_current_clinic_id()))
    WITH CHECK ("ClinicId" = (SELECT public.dental_current_clinic_id()));
REVOKE ALL ON TABLE public."PaymentRefunds" FROM PUBLIC;
REVOKE UPDATE, DELETE ON TABLE public."Payments", public."PaymentRefunds" FROM dental_app;
GRANT SELECT, INSERT ON TABLE public."Payments", public."PaymentRefunds" TO dental_app;
""");
    }

    protected override void Down(MigrationBuilder migrationBuilder)
    {
        // A downgrade removes executable entry points and runtime grants. RLS remains
        // ENABLED/FORCED without policies: an older schema cannot expose clinical data.
        migrationBuilder.Sql("""
REVOKE ALL ON TABLE public."Clinics" FROM dental_app;
ALTER TABLE public."Clinics" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."Clinics" FORCE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public."PlatformAdmins" FROM dental_app;
ALTER TABLE public."PlatformAdmins" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."PlatformAdmins" FORCE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public."PlatformAuditEvents" FROM dental_app;
ALTER TABLE public."PlatformAuditEvents" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."PlatformAuditEvents" FORCE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public."SubscriptionPlans" FROM dental_app;
ALTER TABLE public."SubscriptionPlans" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."SubscriptionPlans" FORCE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public."ClinicSubscriptions" FROM dental_app;
ALTER TABLE public."ClinicSubscriptions" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."ClinicSubscriptions" FORCE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public."Staff" FROM dental_app;
ALTER TABLE public."Staff" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."Staff" FORCE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public."Patients" FROM dental_app;
ALTER TABLE public."Patients" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."Patients" FORCE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public."Visits" FROM dental_app;
ALTER TABLE public."Visits" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."Visits" FORCE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public."DentalChairs" FROM dental_app;
ALTER TABLE public."DentalChairs" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."DentalChairs" FORCE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public."Appointments" FROM dental_app;
ALTER TABLE public."Appointments" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."Appointments" FORCE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public."Invoices" FROM dental_app;
ALTER TABLE public."Invoices" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."Invoices" FORCE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public."Payments" FROM dental_app;
ALTER TABLE public."Payments" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."Payments" FORCE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public."Audit" FROM dental_app;
ALTER TABLE public."Audit" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."Audit" FORCE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public."MedicalAlerts" FROM dental_app;
ALTER TABLE public."MedicalAlerts" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."MedicalAlerts" FORCE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public."ToothFindings" FROM dental_app;
ALTER TABLE public."ToothFindings" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."ToothFindings" FORCE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public."TreatmentPlanItems" FROM dental_app;
ALTER TABLE public."TreatmentPlanItems" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."TreatmentPlanItems" FORCE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public."LabCases" FROM dental_app;
ALTER TABLE public."LabCases" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."LabCases" FORCE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public."SyntheticPatientImages" FROM dental_app;
ALTER TABLE public."SyntheticPatientImages" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."SyntheticPatientImages" FORCE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public."TrustedDevices" FROM dental_app;
ALTER TABLE public."TrustedDevices" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."TrustedDevices" FORCE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public."SyncOperationReceipts" FROM dental_app;
ALTER TABLE public."SyncOperationReceipts" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."SyncOperationReceipts" FORCE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public."MedicalFiles" FROM dental_app;
ALTER TABLE public."MedicalFiles" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."MedicalFiles" FORCE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public."AppointmentWaitlist" FROM dental_app;
ALTER TABLE public."AppointmentWaitlist" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."AppointmentWaitlist" FORCE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public."PaymentRefunds" FROM dental_app;
ALTER TABLE public."PaymentRefunds" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."PaymentRefunds" FORCE ROW LEVEL SECURITY;
DO $rollback$
DECLARE item record;
BEGIN
    FOR item IN SELECT schemaname, tablename, policyname FROM pg_policies
        WHERE schemaname = 'public' AND tablename IN ('Clinics','PlatformAdmins','PlatformAuditEvents','SubscriptionPlans','ClinicSubscriptions','Staff','Patients','Visits','DentalChairs','Appointments','Invoices','Payments','Audit','MedicalAlerts','ToothFindings','TreatmentPlanItems','LabCases','SyntheticPatientImages','TrustedDevices','SyncOperationReceipts','MedicalFiles','AppointmentWaitlist','PaymentRefunds')
    LOOP
        EXECUTE format('DROP POLICY %I ON %I.%I', item.policyname, item.schemaname, item.tablename);
    END LOOP;
END
$rollback$;
DROP FUNCTION public.dental_is_platform_admin();
DROP FUNCTION public.dental_current_clinic_id();
SET LOCAL ROLE dental_auth_definer;
DROP FUNCTION public.dental_staff_email_exists(text);
DROP FUNCTION public.dental_is_first_owner_provisioning(uuid);
DROP FUNCTION public.dental_platform_clinic_staff_counts();
DROP FUNCTION public.dental_lookup_staff_for_login(text);
DROP FUNCTION public.dental_lookup_platform_admin_for_login(text);
DROP FUNCTION public.dental_rls_secret_is_configured();
DROP FUNCTION public.dental_context_is_valid();
RESET ROLE;
""");
    }
}
