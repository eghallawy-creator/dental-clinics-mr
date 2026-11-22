#!/bin/sh
# Run as the PostgreSQL bootstrap superuser, before the API is started.
# Safe to re-run on an existing database: it creates/repairs the dedicated roles
# and transfers public-schema table ownership to dental_migrator.
set -eu

: "${DENTAL_DB_MIGRATOR_PASSWORD:?DENTAL_DB_MIGRATOR_PASSWORD must be set}"
: "${DENTAL_DB_APP_PASSWORD:?DENTAL_DB_APP_PASSWORD must be set}"
: "${POSTGRES_USER:?POSTGRES_USER must be set}"
: "${POSTGRES_DB:?POSTGRES_DB must be set}"

psql -X -v ON_ERROR_STOP=1 \
  -v migrator_password="$DENTAL_DB_MIGRATOR_PASSWORD" \
  -v app_password="$DENTAL_DB_APP_PASSWORD" \
  -v database_name="$POSTGRES_DB" \
  --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" <<'SQL'
SELECT format(
    'CREATE ROLE dental_migrator LOGIN NOSUPERUSER NOBYPASSRLS PASSWORD %L',
    :'migrator_password')
WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'dental_migrator')
\gexec

SELECT format(
    'CREATE ROLE dental_app LOGIN NOSUPERUSER NOBYPASSRLS NOINHERIT PASSWORD %L',
    :'app_password')
WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'dental_app')
\gexec

SELECT 'CREATE ROLE dental_auth_definer NOLOGIN NOSUPERUSER BYPASSRLS'
WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'dental_auth_definer')
\gexec

ALTER ROLE dental_migrator LOGIN NOSUPERUSER NOBYPASSRLS PASSWORD :'migrator_password';
ALTER ROLE dental_app LOGIN NOSUPERUSER NOBYPASSRLS NOINHERIT PASSWORD :'app_password';
ALTER ROLE dental_auth_definer NOLOGIN NOSUPERUSER BYPASSRLS;

GRANT dental_auth_definer TO dental_migrator WITH INHERIT FALSE, SET TRUE;
GRANT CONNECT ON DATABASE :"database_name" TO dental_migrator, dental_app;

ALTER SCHEMA public OWNER TO dental_migrator;
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
GRANT USAGE, CREATE ON SCHEMA public TO dental_migrator;
GRANT USAGE ON SCHEMA public TO dental_app, dental_auth_definer;

-- Existing development databases may have been created by dental_dev or postgres.
-- Transfer object ownership explicitly; the API login must never own a protected table.
DO $$
DECLARE
    item record;
BEGIN
    FOR item IN
        SELECT tablename FROM pg_tables WHERE schemaname = 'public'
    LOOP
        EXECUTE format('ALTER TABLE public.%I OWNER TO dental_migrator', item.tablename);
    END LOOP;

    FOR item IN
        SELECT sequencename FROM pg_sequences WHERE schemaname = 'public'
    LOOP
        EXECUTE format('ALTER SEQUENCE public.%I OWNER TO dental_migrator', item.sequencename);
    END LOOP;
END
$$;

CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA public;

ALTER DEFAULT PRIVILEGES FOR ROLE dental_migrator IN SCHEMA public
    REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
ALTER DEFAULT PRIVILEGES FOR ROLE dental_migrator IN SCHEMA public
    REVOKE ALL ON TABLES FROM PUBLIC;
SQL
