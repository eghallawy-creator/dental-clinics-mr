#!/bin/sh
# Disposable synthetic database only. Existing application databases are never migrated here.
set -eu
: "${POSTGRES_USER:?Set the PostgreSQL bootstrap superuser}"
: "${DENTAL_DB_MIGRATOR_PASSWORD:?Set the disposable migrator password}"
: "${DENTAL_DB_APP_PASSWORD:?Set the disposable app password}"
: "${DENTAL_DB_ADMIN_PASSWORD:?Set the disposable administrator password}"
: "${DENTAL_RLS_HMAC_KEY:?Set the disposable RLS key}"
PGHOST="${PGHOST:-127.0.0.1}"; export PGHOST
PGPORT="${PGPORT:-5432}"; export PGPORT
PGPASSWORD="$DENTAL_DB_ADMIN_PASSWORD"; export PGPASSWORD
POSTGRES_DB="dental_migration_drill_$(date +%s)_$$"; export POSTGRES_DB
api_dll="${DENTAL_API_DLL:-backend/Dental.Api/bin/Release/net10.0/Dental.Api.dll}"
cleanup() { psql -X -U "$POSTGRES_USER" -d postgres -c "DROP DATABASE IF EXISTS \"$POSTGRES_DB\" WITH (FORCE)" >/dev/null; }
trap cleanup EXIT HUP INT TERM
psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d postgres -c "CREATE DATABASE \"$POSTGRES_DB\"" >/dev/null
sh infra/postgres/init/01-roles.sh >/dev/null
ConnectionStrings__Migrator="Host=$PGHOST;Port=$PGPORT;Database=$POSTGRES_DB;Username=dental_migrator;Password=$DENTAL_DB_MIGRATOR_PASSWORD"; export ConnectionStrings__Migrator
migrate() { dotnet "$api_dll" --migrate-db "$@"; }
scalar() { psql -X -qAt -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "$1"; }
migrate InitialSchema
[ "$(scalar 'SELECT count(*) FROM "__EFMigrationsHistory"')" = 1 ]
# Baseline creates no runtime data privileges; missing HMAC must reject security migration.
if migrate >/tmp/dental-migration-missing-secret.log 2>&1; then
    echo 'FAIL: security migration accepted missing database signing key' >&2; exit 1
fi
[ "$(scalar 'SELECT count(*) FROM "__EFMigrationsHistory"')" = 1 ]
sh infra/postgres/provision-rls-secret.sh >/dev/null
migrate
[ "$(scalar 'SELECT count(*) FROM "__EFMigrationsHistory"')" = 2 ]
[ "$(PGPASSWORD="$DENTAL_DB_MIGRATOR_PASSWORD" psql -X -qAt -v ON_ERROR_STOP=1 -U dental_migrator -d "$POSTGRES_DB" -c 'SELECT count(*) FROM "Patients"')" = 0 ]
[ "$(PGPASSWORD="$DENTAL_DB_APP_PASSWORD" psql -X -qAt -v ON_ERROR_STOP=1 -U dental_app -d "$POSTGRES_DB" -c 'SELECT count(*) FROM "Patients"')" = 0 ]
[ "$(scalar "SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='public' AND c.relkind='r' AND c.relrowsecurity AND c.relforcerowsecurity")" = 23 ]
[ "$(scalar "SELECT count(*) FROM pg_policies WHERE schemaname='public'")" = 46 ]
[ "$(scalar "SELECT has_table_privilege('dental_app','public.\"PaymentRefunds\"','UPDATE') OR has_table_privilege('dental_app','public.\"Payments\"','DELETE')")" = f ]
# Only synthetic metadata enters the disposable fixture. Verify rollback preserves it.
scalar "INSERT INTO public.\"Clinics\" (\"Id\",\"Name\",\"MaxUsers\",\"Status\",\"CreatedAt\",\"Version\") VALUES ('10000000-0000-0000-0000-000000000001','SYNTHETIC MIGRATION FIXTURE',5,'active',now(),1)" >/dev/null
migrate InitialSchema --allow-destructive-rollback
[ "$(scalar 'SELECT count(*) FROM "Clinics"')" = 1 ]
[ "$(scalar "SELECT has_table_privilege('dental_app','public.\"Patients\"','SELECT')")" = f ]
[ "$(scalar 'SELECT relforcerowsecurity FROM pg_class WHERE oid = '\''public."Patients"'\''::regclass')" = t ]
migrate
[ "$(scalar 'SELECT count(*) FROM "Clinics"')" = 1 ]
# Full schema rollback is destructive and is rehearsed only in this temporary database.
migrate 0 --allow-destructive-rollback
[ "$(scalar "SELECT to_regclass('public.\"Patients\"') IS NULL")" = t ]
migrate InitialSchema
migrate
[ "$(scalar 'SELECT count(*) FROM "__EFMigrationsHistory"')" = 2 ]
echo 'PASS: EF baseline, missing-key rollback, 23 FORCE-RLS relations, fail-closed downgrade, data preservation, full rollback and reapply'
