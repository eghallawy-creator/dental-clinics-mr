# Backup and restore runbook (engineering template)

This directory is a deployment plan, not an active production backup system.
No production credentials, cloud bucket, schedule, or restore target are configured.

## Responsibility split

- pgBackRest protects PostgreSQL using physical full/differential/incremental
  backups and WAL archiving. Do not copy a live PostgreSQL data directory with
  Restic as a substitute for a database-aware backup.
- Restic protects file/object-store exports, generated reports and approved
  configuration artifacts. It complements pgBackRest; it does not replace it.
- Store backup repositories outside the database host/account. Enable server-side
  object versioning/immutability where supported, and keep encryption passwords
  in a secret manager, not in Git or a committed .env file.

## pgBackRest configuration template

pgbackrest.conf.example is a starting point only. Its pg1-path must match the
PostgreSQL PGDATA path on the actual deployment host. The pgBackRest process
must have access to the PostgreSQL data directory and WAL archive, either on the
same host or through a correctly configured remote host. The current development
Compose file does not install pgBackRest or enable WAL archiving.

Before using it in production:

1. Configure PostgreSQL archive_mode=on and archive_command to call
   pgbackrest --stanza=dental archive-push %p.
2. Configure a separate repository with encryption and restricted credentials.
3. Create the stanza and validate the archive path with stanza-create and
   check before the first backup.
4. Schedule full/differential backups and continuous WAL archiving according to
   an approved RPO/RTO; the retention values in the example are placeholders.
5. Alert on failed backups, stale WAL, repository capacity and failed checks.

Typical operator commands (after deployment-specific configuration):

    pgbackrest --stanza=dental stanza-create
    pgbackrest --stanza=dental check
    pgbackrest --stanza=dental --type=full backup
    pgbackrest --stanza=dental info

Restore drills must use an isolated PostgreSQL instance and a separately verified
backup. Never experiment with restore against the live clinic database. Record
restore duration and confirm row counts, clinic isolation and application health.

## Restic for files and exports

Install a supported Restic release on the backup worker. Configure an S3-compatible
repository (or another supported backend), and provide RESTIC_PASSWORD_FILE
through a secret manager. Example operator session:

    export RESTIC_REPOSITORY='s3:https://OBJECT-STORE-ENDPOINT/dental-files'
    export RESTIC_PASSWORD_FILE='/run/secrets/restic-password'
    restic init                         # once per new repository
    restic backup /srv/dental/uploads /srv/dental/exports
    restic snapshots
    restic check
    restic forget --keep-daily 7 --keep-weekly 4 --keep-monthly 12 --prune
    restic restore latest --target /tmp/dental-restore-test

Replace the example endpoint and paths; do not paste real credentials here.
Only back up approved encrypted file stores. Apply clinic-scoped access controls
before restoring files into an application environment. A successful backup
command is not proof of recoverability: periodically restore into a clean test
location and verify file hashes and metadata.

## Release gates

- [ ] Production backup host and off-host repository selected.
- [ ] Encryption secrets and access roles stored outside Git.
- [ ] PostgreSQL WAL archiving and pgBackRest checks verified.
- [ ] Restic file backup paths and retention approved.
- [ ] Automated schedule, alerting and monitoring configured.
- [ ] Isolated restore drill completed and documented.
- [ ] RPO/RTO and data-retention policy approved for Mauritanian health data.

Source archives reviewed: pgbackrest.zip (MIT) and restic.zip (BSD-2-Clause).
The upstream implementations are installed as deployment tools, not vendored into
this application repository.
