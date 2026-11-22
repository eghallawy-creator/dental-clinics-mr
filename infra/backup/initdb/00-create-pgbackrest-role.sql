-- pgBackRest runs as the local postgres OS account. The development Compose
-- stack uses dental_dev as its initial database superuser, so add a matching
-- local database role for pgBackRest. No password is assigned: local socket
-- authentication follows pg_hba.conf (peer or the local-only initdb rule).
-- PostgreSQL host connections still use SCRAM and this role cannot authenticate
-- over TCP without a password.
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'postgres') THEN
        CREATE ROLE postgres WITH SUPERUSER LOGIN;
    END IF;
END
$$;
