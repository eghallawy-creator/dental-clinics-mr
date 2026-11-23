#!/bin/sh
set -eu

: "${PGPASSWORD:?PGPASSWORD must be set to the local PostgreSQL admin password}"
: "${DENTAL_POWERSYNC_REPLICATION_PASSWORD:?Missing PowerSync replication password}"
: "${DENTAL_POWERSYNC_STORAGE_PASSWORD:?Missing PowerSync storage password}"

psql \
  --host="${PGHOST:-postgres}" \
  --port="${PGPORT:-5432}" \
  --username="${PGUSER:-dental_root}" \
  --dbname="${PGDATABASE:-dental_demo}" \
  --set=ON_ERROR_STOP=1 \
  --set=repl_password="${DENTAL_POWERSYNC_REPLICATION_PASSWORD}" \
  --set=storage_password="${DENTAL_POWERSYNC_STORAGE_PASSWORD}" <<'SQL'
-- Synthetic local environment only. The replication account can read every
-- source row because PowerSync evaluates the signed clinic-scoped Sync Streams.
-- Never reuse these broad local privileges in production without a separate
-- threat model, network boundary and independent security review.
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'dental_powersync_repl') THEN
        CREATE ROLE dental_powersync_repl;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'dental_powersync_storage') THEN
        CREATE ROLE dental_powersync_storage;
    END IF;
END
$$;

ALTER ROLE dental_powersync_repl
    WITH LOGIN REPLICATION BYPASSRLS PASSWORD :'repl_password';
ALTER ROLE dental_powersync_storage
    WITH LOGIN PASSWORD :'storage_password';

SELECT 'CREATE DATABASE powersync_storage OWNER dental_powersync_storage'
WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = 'powersync_storage')
\gexec

GRANT CONNECT ON DATABASE dental_demo TO dental_powersync_repl;
GRANT USAGE ON SCHEMA public TO dental_powersync_repl;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO dental_powersync_repl;
GRANT SELECT ON ALL SEQUENCES IN SCHEMA public TO dental_powersync_repl;
ALTER DEFAULT PRIVILEGES FOR ROLE dental_migrator IN SCHEMA public
    GRANT SELECT ON TABLES TO dental_powersync_repl;

-- PowerSync Service expects a publication named 'powersync'. FOR ALL TABLES is
-- restricted here to the local synthetic database; the Sync Streams below
-- decide which tenant rows each signed device token can receive.
SELECT 'CREATE PUBLICATION powersync FOR ALL TABLES'
WHERE NOT EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'powersync')
\gexec
SQL

echo "PowerSync local replication role, storage database and publication are ready."
