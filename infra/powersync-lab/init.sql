-- Isolated FAKE-data replication source. NEVER run against dental_demo.
-- The signed JWT sub must be fake-clinic-a or fake-clinic-b in this lab.
CREATE TABLE IF NOT EXISTS public.fake_events (
    id UUID PRIMARY KEY,
    owner_id TEXT NOT NULL CHECK (owner_id IN ('fake-clinic-a', 'fake-clinic-b')),
    fake_label TEXT NOT NULL CHECK (fake_label LIKE 'FAKE-%'),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
INSERT INTO public.fake_events (id, owner_id, fake_label)
VALUES
    ('00000000-0000-4000-8000-000000000001', 'fake-clinic-a', 'FAKE-ONLY-A'),
    ('00000000-0000-4000-8000-000000000002', 'fake-clinic-b', 'FAKE-ONLY-B')
ON CONFLICT (id) DO NOTHING;
