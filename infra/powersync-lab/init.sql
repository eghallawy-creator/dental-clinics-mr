-- Isolated FAKE-data replication source. NEVER run against dental_demo.
-- The E2E harness inserts rows using synthetic staff and clinic GUIDs from the API.
CREATE TABLE IF NOT EXISTS public.fake_events (
    id UUID PRIMARY KEY,
    clinic_id UUID NOT NULL,
    owner_id UUID NOT NULL,
    fake_label TEXT NOT NULL CHECK (fake_label LIKE 'FAKE-%'),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
