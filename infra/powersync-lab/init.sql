-- Isolated FAKE-data replication source. NEVER run against dental_demo.
-- The E2E harness inserts rows using synthetic clinic IDs from the authenticated API.
CREATE TABLE IF NOT EXISTS public.fake_patients (
    id UUID PRIMARY KEY,
    clinic_id UUID NOT NULL,
    fake_name TEXT NOT NULL CHECK (fake_name LIKE 'FAKE-%'),
    fake_phone TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
