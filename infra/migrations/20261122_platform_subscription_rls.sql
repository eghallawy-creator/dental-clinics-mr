-- RLS integration for the platform plan catalogue and clinic subscription history.
-- Apply after 20261122_platform_subscription_management.sql and
-- 20261121_postgres_rls_tenant_isolation.sql, as dental_migrator.
-- Platform subscription records are readable/writable only in a signed platform-admin
-- transaction. Staff rows remain clinic-readable; platform admins may INSERT only the
-- first owner during atomic clinic provisioning, but cannot read or update Staff rows.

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
CREATE OR REPLACE FUNCTION public.dental_staff_email_exists(p_email text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
    SELECT public.dental_is_platform_admin()
       AND EXISTS (
           SELECT 1 FROM public."Staff" AS s
           WHERE s."EmailNormalized" = p_email
       )
$$;

REVOKE ALL ON FUNCTION public.dental_staff_email_exists(text) FROM PUBLIC;
ALTER FUNCTION public.dental_staff_email_exists(text) OWNER TO dental_auth_definer;
GRANT EXECUTE ON FUNCTION public.dental_staff_email_exists(text) TO dental_app, dental_migrator;

-- The platform control plane can insert a clinic directory row. RLS still requires
-- a valid signed platform-admin context; clinic users cannot create directory rows.
GRANT INSERT ON public."Clinics" TO dental_app;
GRANT UPDATE ("MaxUsers") ON public."Clinics" TO dental_app;

-- Platform catalogue and subscription history are platform-only. No clinic identity
-- can enumerate plans or subscription records until a separate clinic-read contract
-- is designed and tested.
ALTER TABLE public."SubscriptionPlans" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."SubscriptionPlans" FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS platform_admin_isolation ON public."SubscriptionPlans";
CREATE POLICY platform_admin_isolation ON public."SubscriptionPlans"
    USING ((SELECT public.dental_is_platform_admin()))
    WITH CHECK ((SELECT public.dental_is_platform_admin()));

ALTER TABLE public."ClinicSubscriptions" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."ClinicSubscriptions" FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS platform_admin_isolation ON public."ClinicSubscriptions";
CREATE POLICY platform_admin_isolation ON public."ClinicSubscriptions"
    USING ((SELECT public.dental_is_platform_admin()))
    WITH CHECK ((SELECT public.dental_is_platform_admin()));

REVOKE ALL ON TABLE public."SubscriptionPlans", public."ClinicSubscriptions" FROM PUBLIC;
GRANT SELECT, INSERT, UPDATE ON public."SubscriptionPlans" TO dental_app;
GRANT SELECT, INSERT, UPDATE ON public."ClinicSubscriptions" TO dental_app;

-- Clinic provisioning is the only platform operation that inserts a Staff row.
-- USING stays clinic-scoped, so platform admins cannot SELECT/UPDATE/DELETE staff
-- across clinics. WITH CHECK permits only INSERTs carrying a valid platform context.
DROP POLICY IF EXISTS clinic_isolation ON public."Staff";
CREATE POLICY clinic_isolation ON public."Staff"
    USING ("ClinicId" = (SELECT public.dental_current_clinic_id()))
    WITH CHECK (
        "ClinicId" = (SELECT public.dental_current_clinic_id())
        OR (SELECT public.dental_is_platform_admin())
    );

COMMIT;
