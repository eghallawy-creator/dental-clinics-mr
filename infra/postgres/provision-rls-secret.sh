#!/bin/sh
# Run as the PostgreSQL bootstrap superuser AFTER the application schema exists.
# Deliberately separate from docker-entrypoint init: EF Core EnsureCreated must
# see an empty schema before this non-application table is created.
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
  -v rls_hmac_key="$DENTAL_RLS_HMAC_KEY" \
  --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" <<'SQL'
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
-- Remove stale grants left by older environments, including column-only grants
-- and grants inherited through a role. Keep only the migrator owner and then grant
-- the definer role the one required privilege.
REVOKE ALL ON TABLE public."DentalRlsSecrets" FROM PUBLIC CASCADE;
DO $secret_acl$
DECLARE
    item record;
BEGIN
    FOR item IN
        SELECT DISTINCT grantee.rolname
        FROM (
            SELECT acl.grantee
            FROM pg_class c
            CROSS JOIN LATERAL aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) acl
            WHERE c.oid = 'public."DentalRlsSecrets"'::regclass
            UNION
            SELECT acl.grantee
            FROM pg_attribute a
            CROSS JOIN LATERAL aclexplode(a.attacl) acl
            WHERE a.attrelid = 'public."DentalRlsSecrets"'::regclass
              AND a.attnum > 0
              AND NOT a.attisdropped
        ) grants
        JOIN pg_roles grantee ON grantee.oid = grants.grantee
        WHERE grantee.rolname <> 'dental_migrator'
    LOOP
        EXECUTE format(
            'REVOKE ALL ON TABLE public."DentalRlsSecrets" FROM %I CASCADE',
            item.rolname
        );
    END LOOP;
END
$secret_acl$;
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
