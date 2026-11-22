-- Make security/audit and sync receipt tables append-only for the API role.
-- Apply after the core RLS, platform subscription RLS and PowerSync device migrations.
-- The API may read and append audit metadata, but must never rewrite/delete evidence.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $$
BEGIN
    IF current_user <> 'dental_migrator' THEN
        RAISE EXCEPTION 'Run this migration as dental_migrator, not %', current_user;
    END IF;
END
$$;

ALTER TABLE public."Audit" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."Audit" FORCE ROW LEVEL SECURITY;
ALTER TABLE public."PlatformAuditEvents" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."PlatformAuditEvents" FORCE ROW LEVEL SECURITY;
ALTER TABLE public."SyncOperationReceipts" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."SyncOperationReceipts" FORCE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE
    public."Audit",
    public."PlatformAuditEvents",
    public."SyncOperationReceipts"
FROM PUBLIC, dental_app;

GRANT SELECT, INSERT ON TABLE
    public."Audit",
    public."PlatformAuditEvents",
    public."SyncOperationReceipts"
TO dental_app;

-- TRUNCATE bypasses row-level security. The API runtime login must not have
-- privileges that can bypass tenant filters or alter protected table behavior.
REVOKE TRUNCATE, REFERENCES, TRIGGER, MAINTAIN
ON ALL TABLES IN SCHEMA public
FROM PUBLIC, dental_app;

COMMIT;
