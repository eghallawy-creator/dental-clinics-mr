-- Platform-only RLS for the subscription catalogue and clinic subscription history.
-- Apply as dental_migrator after 20261122_platform_subscription_management.sql
-- and before starting an API build whose startup guard requires these relations.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $$
BEGIN
    IF current_user <> 'dental_migrator' THEN
        RAISE EXCEPTION 'Run this migration as dental_migrator, not %', current_user;
    END IF;
    IF to_regclass('public."SubscriptionPlans"') IS NULL OR
       to_regclass('public."ClinicSubscriptions"') IS NULL THEN
        RAISE EXCEPTION 'Subscription schema must be applied before subscription RLS';
    END IF;
END
$$;

ALTER TABLE public."SubscriptionPlans" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."SubscriptionPlans" FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS platform_subscription_isolation ON public."SubscriptionPlans";
DROP POLICY IF EXISTS platform_subscription_floor ON public."SubscriptionPlans";
CREATE POLICY platform_subscription_isolation ON public."SubscriptionPlans"
    AS PERMISSIVE FOR ALL TO dental_app
    USING ((SELECT public.dental_is_platform_admin()))
    WITH CHECK ((SELECT public.dental_is_platform_admin()));
CREATE POLICY platform_subscription_floor ON public."SubscriptionPlans"
    AS RESTRICTIVE FOR ALL TO PUBLIC
    USING ((SELECT public.dental_is_platform_admin()))
    WITH CHECK ((SELECT public.dental_is_platform_admin()));

ALTER TABLE public."ClinicSubscriptions" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."ClinicSubscriptions" FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS platform_subscription_isolation ON public."ClinicSubscriptions";
DROP POLICY IF EXISTS platform_subscription_floor ON public."ClinicSubscriptions";
CREATE POLICY platform_subscription_isolation ON public."ClinicSubscriptions"
    AS PERMISSIVE FOR ALL TO dental_app
    USING ((SELECT public.dental_is_platform_admin()))
    WITH CHECK ((SELECT public.dental_is_platform_admin()));

CREATE POLICY platform_subscription_floor ON public."ClinicSubscriptions"
    AS RESTRICTIVE FOR ALL TO PUBLIC
    USING ((SELECT public.dental_is_platform_admin()))
    WITH CHECK ((SELECT public.dental_is_platform_admin()));

-- No DELETE: subscription history is retained; cancellation/replacement is an update.
GRANT SELECT, INSERT, UPDATE ON
    public."SubscriptionPlans", public."ClinicSubscriptions" TO dental_app;

COMMIT;
