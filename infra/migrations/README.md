# Database migrations

The project currently uses a Development-only `EnsureCreated` bootstrap and does
not yet have a production EF Core migration baseline.

`20261121_platform_admin_control_plane.sql` is an additive schema draft for the
platform-admin control plane. Review it together with the current PostgreSQL schema,
take and verify a backup, and apply it only through a controlled migration process.
Do not execute it against production until the migration baseline, rollback plan,
schema-drift checks and restore rehearsal are approved.
