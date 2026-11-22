-- Make security and audit history append-only for the runtime API.
-- Run as dental_migrator after the core RLS and PowerSync migrations.
BEGIN;

DO $$
DECLARE
    table_name text;
BEGIN
    FOREACH table_name IN ARRAY ARRAY[
        'Audit',
        'PlatformAuditEvents',
        'SyncOperationReceipts'
    ]
    LOOP
        IF to_regclass(format('public.%I', table_name)) IS NULL THEN
            RAISE EXCEPTION 'Required append-only table public.% is missing', table_name;
        END IF;

        EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', table_name);
        EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', table_name);
    END LOOP;
END
$$;

-- REVOKE ALL also removes corresponding column-level privileges. Re-grant only
-- the two operations the API needs: reading and appending audit/receipt records.
REVOKE ALL PRIVILEGES ON TABLE
    public."Audit",
    public."PlatformAuditEvents",
    public."SyncOperationReceipts"
FROM PUBLIC, dental_app;

GRANT SELECT, INSERT ON TABLE
    public."Audit",
    public."PlatformAuditEvents",
    public."SyncOperationReceipts"
TO dental_app;

-- TRUNCATE bypasses row-level security. The runtime login must not have any
-- schema-wide privilege that can bypass tenant filters or alter table behavior.
REVOKE TRUNCATE, REFERENCES, TRIGGER, MAINTAIN
ON ALL TABLES IN SCHEMA public
FROM PUBLIC, dental_app;

COMMIT;
