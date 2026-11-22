# Backup and restore — operational rehearsal and production gates

This directory now contains an executable **synthetic PostgreSQL backup/PITR rehearsal**.
It is not a production backup deployment: no real clinic data, production credentials,
remote object-store account, backup schedule, or recovery target is configured.

## Tool responsibilities

For paired database/file snapshots, see [CONSISTENCY.md](CONSISTENCY.md) and
`scripts/drill_consistent_backup.sh`. Its native isolated recovery drill has
executed successfully; production write fencing and object export remain open.

- **pgBackRest 2.60.1** protects PostgreSQL with encrypted full/differential/incremental
  backups, WAL archiving, integrity checks and point-in-time recovery (PITR).
- **Restic 0.20.0** protects file/object-store exports and attachments outside PostgreSQL.
  It is not a substitute for a database-aware PostgreSQL backup.
- The upstream source archives are reviewed for their MIT and BSD-2-Clause licenses.
  We build/use pinned upstream releases as deployment tools; we do not vendor either
  backup engine's entire source tree into the .NET/Flutter application.

## Local PostgreSQL backup-enabled stack

The normal `infra/compose.yaml` remains unchanged. For an isolated local rehearsal,
use the optional overlay. It builds a PostgreSQL 17 image with pgBackRest 2.60.1
compiled from the official release tarball and verifies the published SHA-256 checksum.

The application Compose stack requires three distinct database secrets:
`DENTAL_DB_ADMIN_PASSWORD`, `DENTAL_DB_MIGRATOR_PASSWORD` and
`DENTAL_DB_APP_PASSWORD`. Load them from your ignored local environment or secret
manager (see the root `.env.example`), then supply the backup encryption secret.
Do not commit any of these values:

    export PGBACKREST_REPO1_CIPHER_PASS="$(openssl rand -base64 48)"

Start the backup-enabled development database:

    docker compose -f infra/compose.yaml -f infra/backup/compose.backup.yaml up -d --build postgres

The optional overlay enables `archive_mode=on`, `archive_command` and `archive_timeout`.
The isolated automated drill uses a separate Compose base with no published port,
application credentials or application volumes. Its `DENTAL_DB_PASSWORD` is only
for that disposable fixture, and does not configure the application stack.

The database container and pgBackRest use the same pinned binary so WAL archiving and
backup operations cannot silently use different pgBackRest versions. The init SQL
adds a local `postgres` database role for pgBackRest when the demo database was first
created with `POSTGRES_USER=dental_dev`. If you attach this overlay to an already
initialized development volume, create/verify that local superuser role manually
before running `stanza-create`; init scripts are not rerun for existing volumes.

Create and validate the stanza once:

    docker compose -f infra/compose.yaml -f infra/backup/compose.backup.yaml exec -T -u postgres postgres pgbackrest --stanza=dental stanza-create
    docker compose -f infra/compose.yaml -f infra/backup/compose.backup.yaml exec -T -u postgres postgres pgbackrest --stanza=dental check

Run an initial full backup, then differential and incremental backups. The synthetic acceptance drill below verifies a full → differential → incremental chain:

    docker compose -f infra/compose.yaml -f infra/backup/compose.backup.yaml exec -T -u postgres postgres pgbackrest --stanza=dental --type=full backup
    bash scripts/pgbackrest_backup.sh diff
    bash scripts/pgbackrest_backup.sh incr

Inspect backup metadata:

    docker compose -f infra/compose.yaml -f infra/backup/compose.backup.yaml exec -T -u postgres postgres pgbackrest --stanza=dental info

The local repository is a Docker volume on the same machine. It is useful for development
and restore rehearsals but **is not disaster recovery** if the host or its disks are lost.

## Automated synthetic PITR acceptance test

Run only against the dedicated synthetic drill. It creates a uniquely named Compose
project and disposable volumes, generates fake marker rows, performs an encrypted
full backup, archives WAL, restores to a separate empty PostgreSQL data volume, and
verifies the full/differential/incremental backup chain and that PITR includes transactions committed before the target time while excluding a transaction committed after it.

    export DENTAL_DB_PASSWORD='Synthetic-Only-Database-Password'
    export PGBACKREST_REPO1_CIPHER_PASS='Synthetic-Only-Encryption-Passphrase-At-Least-32-Bytes'
    DENTAL_BACKUP_DRILL_CONFIRM=SYNTHETIC_ONLY bash scripts/drill_pgbackrest_synthetic.sh

The script refuses to run without the explicit `SYNTHETIC_ONLY` confirmation. It never
reads the application database, patient directories, or real medical files. The CI
workflow runs the same drill with synthetic-only credentials.

Restic's separate synthetic file drill verifies repository encryption, a full
`check --read-data`, restore and SHA-256 equality. CI installs pinned Restic 0.20.0,
verifies the SHA256SUMS signature using the pinned upstream signing-key fingerprint,
then verifies the release asset against that authenticated checksum manifest.
Run the local Restic fixture drill with an installed Restic binary:

    DENTAL_RESTIC_DRILL_CONFIRM=SYNTHETIC_ONLY bash scripts/drill_restic_synthetic.sh

CI also runs separate encrypted S3-compatible SeaweedFS drills for pgBackRest repo2
and Restic, each restoring to an isolated target and verifying the recovered markers
or file hashes. All four CI drills upload short-retention, machine-readable JSON
evidence when their restore assertions complete; reports contain synthetic metadata,
backup/snapshot IDs, timings and hashes only — never credentials or patient data.

## External off-site Restic repository

The SeaweedFS CI drill proves S3-compatible backup/restore against a disposable
lab. For a real deployment, use an independent off-site S3 provider rather than
the same SeaweedFS cluster that stores active medical files.

- `infra/backup/restic.s3.env.example` shows the required environment shape.
- `scripts/restic_backup_offsite.sh` requires an `s3:https://` repository,
  Restic 0.20.0, a mounted password file with mode 0600/0400, and a restricted
  S3 identity supplied by a secret manager.
- The source must be a completed medical-object export, never a live PostgreSQL
  data directory or Docker volume. pgBackRest remains responsible for PostgreSQL.
- The wrapper refuses to initialize repositories implicitly and never runs
  `forget --prune`; retention and legal-hold rules require explicit approval.
- `DENTAL_RESTIC_VERIFY_FULL=1` requests a full `restic check --read-data`.

The external provider, bucket versioning/Object Lock, credentials, restore target,
and clean-host restore drill are not configured or tested here. The wrapper is
not evidence of production off-site readiness.

## Production architecture requirements — not yet configured

Before any real clinic data is stored, production must have all of the following:

1. A separate backup host or S3-compatible object store, with a separate account and
   credentials from the database host. Configure pgBackRest's remote repository
   (S3, Azure, GCS or SFTP) and a second independent copy where required.
2. Object versioning plus immutability/object-lock or equivalent protection against
   accidental deletion and ransomware. A local Docker volume alone is insufficient.
3. Encryption secrets delivered from a secret manager or orchestrator secret mount.
   The pgBackRest passphrase is supplied as `PGBACKREST_REPO1_CIPHER_PASS`; Restic uses
   `RESTIC_PASSWORD_FILE`. Keep recovery keys in a separately controlled escrow.
4. A documented RPO/RTO, retention policy, backup schedule, capacity thresholds,
   alerting for failed backups/stale WAL, and a named operator.
5. A clean-host restore rehearsal that restores the database and every external file
   store, verifies hashes and metadata, and checks clinic isolation and application health.
6. A tested per-clinic logical export/restore procedure if single-clinic recovery is
   required. Physical pgBackRest restore recovers the PostgreSQL cluster, not one tenant.
7. A tested strategy for device-local, not-yet-synchronized changes. Server backups do
   not recover data that exists only on an offline phone.
8. Legal/privacy review of health-data location, retention, access, deletion and recovery
   procedures for Mauritania.

## Current application boundary

The current prototype is not approved for real patient data. Synthetic image bytes
inside PostgreSQL are covered by pgBackRest. The private medical-file prototype
stores PostgreSQL metadata and external S3-compatible object bytes, requiring a
coordinated pair of backups as described in CONSISTENCY.md. A live object exporter
and maintenance fence are not implemented. Do not back up an active PostgreSQL
data directory with Restic.

No backup or restore endpoint is exposed through the public clinic API. Production
restore remains an infrastructure-operator action, performed against an isolated target
until the restore is verified and explicitly approved.

## Production S3 configuration template

A non-secret S3-compatible pgBackRest template is provided at
`infra/backup/pgbackrest.s3.conf.example`. It is intentionally not wired into
the local Compose overlay: production must supply a pre-created bucket, endpoint,
region, dedicated least-privilege credentials, encryption passphrase, and
versioning/immutability policy through the deployment secret manager.

Set these environment variables in the pgBackRest service process:
`PGBACKREST_REPO1_CIPHER_PASS`, `PGBACKREST_REPO1_S3_KEY`, and
`PGBACKREST_REPO1_S3_KEY_SECRET`. Do not put their values in GitHub, Compose
files, command-line arguments, or logs. Verify the exact endpoint, region,
bucket permissions, TLS certificate chain, Object Lock behavior, and a full
remote restore before designating the bucket as the production repository.

This template is not a configured production backup destination. The production
S3 endpoint, bucket, credentials, retention/legal policy, and restore host must
be supplied and tested by the deployment owner.


## What the remote S3 drills prove — and do not prove

The pgBackRest remote drill is intentionally separate from the local-only PITR drill.
It creates a throwaway SeaweedFS bucket, writes encrypted full/differential/incremental
backup sets to repo2, checks the remote repository, and restores a separate PostgreSQL
volume specifically from repo2. The Restic remote drill writes to a unique synthetic
prefix, runs a full data read check, restores the fixture, and compares bytes. Both
scripts require explicit synthetic-only opt-in and do not delete remote objects.

These CI labs are single-node ephemeral test services. They prove S3 protocol and
client-side repository encryption compatibility for the pinned tools; they do not prove
off-host disaster recovery, SeaweedFS multi-node durability, Object Lock/immutability,
TLS certificate deployment, independent host failure recovery, production IAM scoping,
or legal approval for health-data residency.

## Scheduling and operational readiness

pgBackRest has no built-in scheduler. Schedule full/differential/incremental backups
for **each repository separately**, and monitor last-success time, WAL archive queue,
free disk space, repository verification, and remote endpoint health. The repository
contains operator scripts but does not yet install host systemd timers, alert webhooks,
or an approved clinic RPO/RTO. Those depend on the production host, secret manager,
retention/legal policy, and the operator/on-call destination. A clean-host restore and
a real off-host target remain mandatory before production readiness.
