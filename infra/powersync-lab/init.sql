-- Isolated synthetic PowerSync replication source; NEVER run against dental_demo.
CREATE TABLE IF NOT EXISTS public.fake_events (
    id UUID PRIMARY KEY,
    fake_label TEXT NOT NULL CHECK (fake_label LIKE 'FAKE-%'),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
INSERT INTO public.fake_events (id, fake_label)
VALUES ('00000000-0000-4000-8000-000000000001', 'FAKE-POWERSYNC-LAB')
ON CONFLICT (id) DO NOTHING;
