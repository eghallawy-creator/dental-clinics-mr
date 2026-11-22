#!/bin/sh
# Run as the PostgreSQL bootstrap superuser AFTER the application schema exists.
# Deliberately separate from schema migrations: provision the protected key after
# InitialSchema exists and before the reviewed isolation migration is applied.
set -eu

: "${DENTAL_DB_ADMIN_PASSWORD:?DENTAL_DB_ADMIN_PASSWORD must be set}"
: "${DENTAL_RLS_HMAC_KEY:?DENTAL_RLS_HMAC_KEY must be set}"
POSTGRES_USER="${POSTGRES_USER:-dental_root}"
POSTGRES_DB="${POSTGRES_DB:-dental_demo}"
export PGPASSWORD="${PGPASSWORD:-$DENTAL_DB_ADMIN_PASSWORD}"

case "$DENTAL_RLS_HMAC_KEY" in
  *[!0-9a-fA-F]*|"")
    echo "DENTAL_RLS_HMAC_KEY must contain hexadecimal characters only" >&2
    exit 1
    ;;
esac
[ "${#DENTAL_RLS_HMAC_KEY}" -eq 64 ] || {
  echo "DENTAL_RLS_HMAC_KEY must be exactly 64 hexadecimal characters" >&2
  exit 1
}

psql -X -v ON_ERROR_STOP=1 \
  --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" <<'SQL'
\getenv rls_hmac_key DENTAL_RLS_HMAC_KEY
DO $$
DECLARE
    missing text[];
BEGIN
    SELECT array_agg(required.name ORDER BY required.name)
      INTO missing
    FROM unnest(ARRAY[
        'Clinics', 'Staff', 'Patients', 'Visits', 'DentalChairs',
        'Appointments', 'Invoices', 'Payments', 'Audit', 'MedicalAlerts',
        'ToothFindings', 'TreatmentPlanItems', 'LabCases',
        'SyntheticPatientImages', 'PlatformAdmins', 'PlatformAuditEvents'
    ]) AS required(name)
    WHERE to_regclass(format('public.%I', required.name)) IS NULL;

    IF missing IS NOT NULL THEN
        RAISE EXCEPTION
            'Create the Dental application schema before provisioning DentalRlsSecrets. Missing: %',
            array_to_string(missing, ', ');
    END IF;
END
$$;

CREATE TABLE IF NOT EXISTS public."DentalRlsSecrets" (
    "Id" smallint PRIMARY KEY CHECK ("Id" = 1),
    "Secret" bytea NOT NULL CHECK (octet_length("Secret") = 32),
    "CreatedAt" timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public."DentalRlsSecrets" OWNER TO dental_migrator;
REVOKE ALL ON TABLE public."DentalRlsSecrets" FROM PUBLIC, dental_app;
GRANT SELECT ON TABLE public."DentalRlsSecrets" TO dental_auth_definer;
INSERT INTO public."DentalRlsSecrets" ("Id", "Secret")
VALUES (1, decode(:'rls_hmac_key', 'hex'))
ON CONFLICT ("Id") DO NOTHING;

SELECT CASE
    WHEN "Secret" = decode(:'rls_hmac_key', 'hex') THEN 'true'
    ELSE 'false'
END AS rls_key_matches
FROM public."DentalRlsSecrets"
WHERE "Id" = 1
\gset
\if :rls_key_matches
\else
    \echo 'The existing database RLS key does not match DENTAL_RLS_HMAC_KEY; refusing implicit rotation.'
    \quit 1
\endif
SQL
