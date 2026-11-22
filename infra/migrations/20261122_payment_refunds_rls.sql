-- Payment/refund rows are append-only. Retention and reconciliation use reviewed maintenance tooling.
BEGIN;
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
COMMIT;
