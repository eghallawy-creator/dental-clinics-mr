# Database migrations

The project currently uses a Development-only `EnsureCreated` bootstrap and does
not yet have a production EF Core migration baseline.

`20261121_platform_admin_control_plane.sql` is an additive schema draft for the
platform-admin control plane. Review it together with the current PostgreSQL schema,
take and verify a backup, and apply it only through a controlled migration process.
Do not execute it against production until the migration baseline, rollback plan,
schema-drift checks and restore rehearsal are approved.


`20261122_powersync_clinical_sync.sql` is an additive draft for the existing
`TrustedDevices` registry, clinic-global stable `SyncOperationReceipts` and the new
`Visits.OperationId` idempotency key. Operation UUIDs are unique per clinic,
not per device, so a restored queue replayed from a replacement device cannot
apply the same mutation twice. It is not auto-applied and does not
create an EF Core migration baseline. Review the exact production schema,
tenant RLS policies, backup/restore plan and rollback strategy before controlled
execution. Do not apply the older `SyncDevices` draft from PR #38: it describes
a different device-registry model and is not compatible with the consolidated
`TrustedDevices` implementation.
