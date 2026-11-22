-- RLS integration for the platform plan catalogue and clinic subscription history.
-- Apply after 20261122_platform_subscription_management.sql and
-- 20261121_postgres_rls_tenant_isolation.sql, as dental_migrator.
-- Uses the same two-policy model as the core RLS migration:
--   PERMISSIVE: dental_app + trusted dental_migrator
--   RESTRICTIVE: PUBLIC floor
-- Platform subscription records are platform-only. Staff remains clinic-readable;
-- platform admins may INSERT a first owner but may not read/update/delete Staff rows.

BEGIN;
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

COMMIT;
