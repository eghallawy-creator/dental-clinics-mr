# Database migrations

The project currently uses a Development-only `EnsureCreated` bootstrap and does
not yet have a production EF Core migration baseline.

`20261121_platform_admin_control_plane.sql` is an additive schema draft for the
platform-admin control plane. Review it together with the current PostgreSQL schema,
take and verify a backup, and apply it only through a controlled migration process.
Do not execute it against production until the migration baseline, rollback plan,
schema-drift checks and restore rehearsal are approved.

`20261122_powersync_device_registry.sql` is an additive draft for the enrolled
PowerSync device registry. It is not auto-applied. Review it against the current
schema, verify backup and restore, and apply only through the controlled
migration process. The API model and Development-only bootstrap are updated
for synthetic tests; this does not establish production schema readiness.
