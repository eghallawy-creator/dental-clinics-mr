# Backup and restore — operational rehearsal and production gates

This directory now contains an executable **synthetic PostgreSQL backup/PITR rehearsal**.
It is not a production backup deployment: no real clinic data, production credentials,
remote object-store account, backup schedule, or recovery target is configured.

## Tool responsibilities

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

Set the demo database password and a unique encryption passphrase in the shell or
secret manager. Do not commit either value:

    export DENTAL_DB_PASSWORD='a-unique-local-demo-password'
    export PGBACKREST_REPO1_CIPHER_PASS="$(openssl rand -base64 48)"

Start the backup-enabled development database:

    docker compose -f infra/compose.yaml -f infra/backup/compose.backup.yaml up -d --build postgres

The optional overlay enables `archive_mode=on`, `archive_command` and `archive_timeout`.
The database container and pgBackRest use the same pinned binary so WAL archiving and
backup operations cannot silently use different pgBackRest versions. The init SQL
creates a local `postgres` database role for a fresh volume. The
`pgbackrest_init.sh` script also idempotently creates or normalizes that role on an
already-initialized volume, using the existing `dental_dev` database administrator
over loopback and reading its password inside the container. The role is a
passwordless local superuser reserved for pgBackRest's Unix-socket connection as
the `postgres` OS account; do not expose it through a permissive TCP authentication
rule.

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
- The scheduled systemd runner is `scripts/restic_backup_offsite.sh`. It enforces
  HTTPS S3, pins Restic 0.20.0, rejects embedded repository credentials and
  group/world-accessible or symlinked password files, and refuses PostgreSQL,
  pgBackRest, Docker and protected system paths.
- `scripts/restic_backup.sh` is an alternative for multiple explicit source paths;
  it is not the production systemd runner unless the unit is deliberately changed.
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

The current prototype is not approved for real patient data. Its synthetic image model
stores bytes in PostgreSQL for testing; pgBackRest protects the database contents.
Restic becomes the file/object-store backup path when external clinical attachments are
implemented. Do not back up an active PostgreSQL data directory with Restic.

## Medical object backup contract (depends on PR #42)

The production medical-file backup should use an **application-level S3 export** from
the dedicated medical bucket/prefix, not a blind copy of SeaweedFS's live data
directory. The medical API in PR #42 generates opaque keys of the form
`medical-files/{32 lowercase hex}`; clinic and patient identifiers are not part of
the object key.

The required exporter contract is:

- Capture a stable export/snapshot point and copy every object under the approved
  medical prefix into a staging directory.
- Write a manifest containing the snapshot ID, export start/completion UTC times,
  object key, byte length, SHA-256 and (where supported) S3 version ID for every
  object. Do not put patient/clinic identifiers or original filenames in object
  keys or operational logs.
- Verify every exported object's byte length and SHA-256 against the restored
  PostgreSQL `MedicalFiles.ByteLength` and `MedicalFiles.Sha256Hex` metadata.
- Publish a completion marker/manifest atomically only after the entire export and
  all hashes have been verified. Restic must back up only that completed staging
  export, never a directory while the exporter is still writing it.

The required staging layout is:

```text
<export-root>/
  .dental-export-manifest.json
  .dental-export-complete        # lowercase SHA-256 of the exact manifest bytes
  medical-files/
    <32 lowercase hex object key>
```

The manifest must include `schema_version=1`, `status=complete`, `snapshot_id`,
`source_bucket` (which must equal `DENTAL_MEDICAL_SOURCE_BUCKET`),
`source_prefix=medical-files/`, export start/completion UTC timestamps,
`database_verification` (database snapshot ID/time, verified UTC timestamp, rows
checked and rows matched), and an object array with key/path/byte_length/uppercase
SHA-256. The backup wrapper invokes
`scripts/validate_restic_source.py --kind medical-export`; it rejects missing or
mismatched completion markers, unexpected files, symlinks, non-private permissions,
row-count mismatches, byte-length mismatches and SHA-256 mismatches before it calls
Restic. OpenBao uses the separate `openbao-snapshot` source kind and its snapshot
manifest is independently hash/size-checked.

The production S3-to-staging exporter and the database-aware manifest generator
are **not implemented yet**. The validator and fail-closed gate are in place, but
until the exporter creates this layout, the medical Restic job will correctly
refuse to run. Therefore the current Restic job is not yet a backup of live
medical objects.

The optional `scripts/restic_backup.sh` multi-path wrapper is reserved for other
explicitly allow-listed host paths. It does not replace this medical export
contract and must not be used to bypass the manifest gate for patient files.

Do not enable `dental-restic-backup.timer` for medical objects until the S3 exporter
and database-aware manifest generator are deployed and a real export passes this
validator. Before that point, a failed timer is the intended fail-closed behavior,
not evidence that medical files are being protected.

For a coherent database-plus-files recovery point, use the earlier of (a) the
latest time covered by confirmed remote WAL and (b) the snapshot start time of the
latest fully completed object export. A daily object export permits an attachment
RPO of up to 24 hours even when WAL archiving is much more frequent; set the export
cadence from the approved clinical RPO, not from the database schedule alone.

Single-clinic recovery is also a separate workflow: restore PostgreSQL to an
isolated PITR target, then use the authorized clinic context/RLS to select only
that clinic's `MedicalFiles` rows and restore only the referenced object keys.
Preserve composite clinic foreign keys and audit history; do not run a generic
whole-database dump/restore as a tenant-level recovery shortcut. This PR does not
claim single-clinic restore support.

## SeaweedFS filer infrastructure recovery

If the objective is to rebuild the SeaweedFS filer cluster itself, protect both
volume/object bytes and filer metadata. Use SeaweedFS's supported filer backup or
replication path for file bytes, and a matching metadata snapshot/continuous
metadata-backup path for namespace and file-to-chunk mappings. Metadata alone does
not contain image bytes; volume data without matching metadata is not a complete
filer recovery. Use one consistent recovery point: quiesce writes for an offline
snapshot or use a supported replication checkpoint, then verify file contents
before reconnecting the API.

This infrastructure-level recovery is distinct from the application-level S3
export above. PR #32 currently provides only a disposable synthetic S3 lab; it
does not deploy the production filer, implement the application export, or provide
a production object-store restore path.

## Clean-host recovery sequence

The synthetic drills restore into disposable, empty targets; they do not authorize
an in-place production overwrite. For a disaster-recovery rehearsal:

1. Provision an isolated replacement host and empty PostgreSQL data volume. Keep
   application traffic stopped and retain the original host/repository unchanged.
2. Restore from the selected remote pgBackRest repository explicitly
   (`--repo=2`) and choose a recorded UTC target time. Use
   `--type=time --target=... --target-action=promote`; ensure the generated
   `restore_command` reads WAL from the same repository used for the restore.
3. Start the restored PostgreSQL cluster in an isolated network with
   `archive_mode=off`; keep it disconnected from the production primary. Wait
   until recovery has completed and the target action has promoted it
   (`pg_is_in_recovery() = false`). Run `pgbackrest check`, inspect the restore
   logs, and compare application-level record counts and integrity checks.
4. Restore Restic data to a staging directory, never over the live object store.
   Verify the completion manifest and each object's key, byte length and SHA-256
   against the restored `MedicalFiles` rows before making objects available.
5. If SeaweedFS is in use, restore its volume data and matching filer metadata from
   the same recovery point, then run the SeaweedFS file/volume verification tools.
6. Run API health checks and cross-clinic RLS tests using synthetic accounts.
   Keep the replacement isolated until the operator approves traffic cutover.

A physical pgBackRest restore recovers the PostgreSQL cluster, not one clinic.
The synthetic `restore_rto_seconds` evidence measures the database drill only; the
full service RTO must also include object export/restore, integrity verification,
API readiness and cross-clinic RLS checks. No production single-clinic recovery
procedure is claimed by this PR.

## Scheduling and operational readiness

pgBackRest has no built-in scheduler. Schedule full/differential/incremental backups
for **each repository separately**, and monitor last-success time, WAL archive queue,
free disk space, repository verification, and remote endpoint health. The repository
contains systemd timer templates, operator scripts and an optional HTTPS alert hook.
The unit files are not installed or enabled on any production host, and no clinic RPO/RTO
or on-call destination has been approved. A clean-host restore and a real off-host target
remain mandatory before production readiness.


## Operator setup and example schedule

The repository now includes a first-run initializer, explicit per-repository backup
runner, Restic source allow-list runner, systemd timer templates, and an optional HTTPS
failure notification hook:

- `scripts/pgbackrest_init.sh`: build/start the backup-enabled PostgreSQL service,
  create the stanza in every configured repository, and run `check`.
- `scripts/pgbackrest_backup.sh full|diff|incr`: start/wait for PostgreSQL, check
  each configured repository, then run the requested backup separately in repo1 and
  repo2 when remote S3 is enabled.
- `scripts/restic_backup_offsite.sh`: the systemd production wrapper for one completed
  clinical-file export directory and a remote HTTPS S3-compatible Restic repository.
  It refuses root, PostgreSQL, pgBackRest, Docker and protected kernel/runtime paths,
  verifies the repository is initialized, and never runs prune/forget.
- `scripts/restic_backup.sh`: an alternative for multiple explicitly allow-listed
  absolute source paths in `/etc/dental-backup/restic-paths.txt`. It applies the same
  database/system path exclusions and requires a private Restic password file.
- `scripts/backup_alert.sh`: log a failure and optionally send a message to a private
  HTTPS ntfy topic. The message contains only the failed unit, host and timestamp.

The sample timers use UTC and are a starting point, **not an approved clinic RPO/RTO**:

| Timer | Example cadence |
|---|---|
| pgBackRest full | Sunday 01:00 UTC |
| pgBackRest differential | Daily 02:00 UTC |
| pgBackRest incremental | 00:00, 06:00, 12:00, 18:00 UTC |
| Restic external files | Daily 03:00 UTC |
| pgBackRest full repository verification | Saturday 04:00 UTC |
| Restic full data verification | Sunday 04:00 UTC |

WAL archiving is continuous while PostgreSQL runs. If every configured repository is
unavailable, PostgreSQL cannot safely recycle the unarchived WAL and disk usage can
grow; monitor the WAL spool, `pg_wal`, free disk and remote health.

The Compose overlay persists `/var/spool/pgbackrest` in the named
`dental_pgbackrest_spool` volume and persists pgBackRest logs separately. This is
mandatory with `archive-async=y`: never use tmpfs or an ephemeral container layer
for the spool, and never delete/recreate the spool volume while PostgreSQL is
running. Losing this spool can interrupt pending asynchronous archive bookkeeping or
restore-queue state and jeopardize remote archive consistency/PITR, even if the
database container itself remains healthy. The production S3 template also enables async
archiving; provision the spool and log directories as durable, postgres-owned
paths on the database host before enabling it.

Do not add `archive-push-queue-max` casually. If that limit is reached, pgBackRest
can acknowledge and drop queued WAL to protect PostgreSQL disk availability, which
breaks PITR until a new base backup is taken. Prefer monitoring spool and disk growth;
if a queue cap is required, size it against measured WAL generation and test the
limit/failure alert path explicitly.

### Host configuration (after review/merge and target-host approval)

1. Place the repository at `/opt/dental-clinics-mr` or edit the unit paths to match
   the deployment.
2. Create `/etc/dental-backup` with mode 0700. Copy the pgBackRest and alert examples
   from `infra/backup/env/` there, remove all `REPLACE_...` values, and set mode 0600.
   Use `restic.s3.env.example` as `restic.env` for the systemd off-site export wrapper.
   Set `COMPOSE_PROJECT_NAME` to the exact project name used by the running Dental
   stack; the example `infra` is only the Compose default for this repository.
3. Set `DENTAL_BACKUP_S3=1` only after provisioning a separate private S3-compatible
   endpoint, bucket, TLS certificate, least-privilege access key, and an independent
   repository cipher passphrase. Keep `PGBACKREST_S3_VERIFY_TLS=y`.
4. Run `sudo /opt/dental-clinics-mr/scripts/pgbackrest_init.sh` once. Confirm the
   stanza/check output for both repositories, then run a full backup:
   `sudo /opt/dental-clinics-mr/scripts/pgbackrest_backup.sh full`.
5. Create `/etc/dental-backup/restic-password` with a separate randomly generated
   Restic password and mode 0600. In `restic.env`, set `DENTAL_BACKUP_SOURCE_DIR`
   to a completed, mounted clinical-file export directory and set the remote S3
   repository/credentials. Initialize the off-site repository once, explicitly:

       sudo bash -c 'set -a; . /etc/dental-backup/restic.env; set +a; DENTAL_RESTIC_INIT_CONFIRM=I_UNDERSTAND /opt/dental-clinics-mr/scripts/restic_init_offsite.sh'

   Then run `scripts/restic_backup_offsite.sh` once and confirm a snapshot before
   enabling timers. The systemd timer uses that off-site wrapper; do not point it at
   PostgreSQL's live data directory. For a multi-path setup instead, use
   `restic.env.example`, copy `restic-paths.example` to `restic-paths.txt`, and
   change the service ExecStart to `scripts/restic_backup.sh`.
6. Install the unit and timer files, then enable the timers only after a successful
   initial backup and a documented restore test:

       sudo install -m 0644 /opt/dental-clinics-mr/infra/backup/systemd/*.service /etc/systemd/system/
       sudo install -m 0644 /opt/dental-clinics-mr/infra/backup/systemd/*.timer /etc/systemd/system/
       sudo systemctl daemon-reload
       sudo systemctl enable --now dental-pgbackrest-full.timer dental-pgbackrest-diff.timer dental-pgbackrest-incr.timer
       sudo systemctl enable --now dental-restic-backup.timer
       sudo systemctl enable --now dental-pgbackrest-verify.timer dental-restic-verify.timer

7. Configure the optional private HTTPS alert topic in `alerts.env`, then inspect
   failures with `systemctl status` and `journalctl -u 'dental-pgbackrest-backup@*'`.
8. Run `scripts/pgbackrest_verify.sh` and `scripts/restic_verify.sh` manually before
   relying on the weekly verification timers.

Do not enable the Restic timer until `DENTAL_BACKUP_SOURCE_DIR` points to an actual,
mounted, approved completed export. Do not enable production timers or send patient
data to the synthetic SeaweedFS CI lab.

## Remaining production acceptance gates

- Provision a remote SeaweedFS/S3 host on a different failure domain; the CI service is
  ephemeral and is not off-host disaster recovery.
- Enable and verify production TLS, private networking, bucket policy, versioning and
  immutable retention/Object Lock where supported by the selected SeaweedFS version.
- Store independent DB, S3 and Restic recovery secrets in an approved secret manager
  with a documented offline recovery/escrow procedure.
- Approve clinic-specific retention, RPO, RTO, data residency and alert escalation.
- Run a clean-host restore from the remote repository and verify the application,
  clinic isolation, files, and audit trail.
- Connect the Restic source list to the real clinical file/object-store export path;
  the application file-store integration is a separate release gate.


Restic pruning/forget is intentionally not automated in these templates. A retention
policy must be approved for clinical records, legal hold and off-site storage before
any deletion/prune job is enabled.


## OpenBao Raft snapshot backup

A separate backup path is provided for the OpenBao Transit KMS state used by medical object storage.

- Create a dedicated OpenBao AppRole using openbao-snapshot-policy.hcl. Its token may read sys/storage/raft/snapshot and revoke only itself through auth/token/revoke-self; it must not read or modify Transit secrets, policies, other auth methods, or cluster configuration.
- Use a separate S3 bucket/prefix, S3 access key and Restic password from the medical-file backup repository. Do not combine KMS recovery state and clinical-object backups under one credential set.
- Install the example environment file as /etc/dental-backup/openbao-backup.env with mode 0600. Inject a short-lived AppRole secret ID and the dedicated S3 credentials from the secret manager; configure BAO_ADDR with HTTPS and BAO_CACERT with the trusted CA. The script exchanges the AppRole credentials for a short-lived read-only token for each backup run, disables the CLI's default token helper (BAO_TOKEN_PATH=/dev/null) so it cannot reuse a cached administrator token, does not persist the temporary token, revokes the token immediately after the snapshot stream closes, and keeps it unexported so the Restic process never receives it. TLS verification is mandatory.
- Initialize the dedicated Restic repository once as an authorized operator. The backup script intentionally refuses to initialize a missing repository.
- Install the service and timer from infra/backup/systemd, then enable dental-openbao-snapshot-backup.timer. The script takes a Raft snapshot, records a SHA-256 manifest and uploads it using the off-site Restic wrapper with the openbao-raft-snapshot tag.
- The last-success stamp is written only after Restic backup and repository checks complete. Monitor the timer and alert on a stale/missing stamp. Retention parameters default to 14 daily, 8 weekly and 12 monthly for OpenBao, and 7/4/12 for the generic wrapper. Destructive forget/prune is disabled by default; enable OPENBAO_RESTIC_PRUNE_ENABLED=1 or RESTIC_PRUNE_ENABLED=1 only after the data-retention policy is approved. When enabled, pruning is scoped to the matching host and tag.

Important: this is a backup path, not yet a certified restore. OpenBao snapshots must be restored into an isolated target with compatible seal/recovery configuration; keep Shamir recovery shares or auto-unseal recovery material in a separate offline custody system. The production release gate remains open until a clean-cluster restore proves the Transit key can decrypt both pre-rotation and post-rotation SeaweedFS objects.


### Provision the backup-only AppRole

Run these commands as an OpenBao administrator during deployment, then inject the resulting role ID and secret ID through the secret manager. Do not place generated values in Git.

```bash
bao policy write openbao-snapshot-backup infra/backup/openbao-snapshot-policy.hcl
bao auth enable approle  # only if the approle mount is not already enabled
bao write auth/approle/role/dental-openbao-snapshot-backup \
  token_policies=openbao-snapshot-backup \
  token_no_default_policy=true \
  token_ttl=1h token_max_ttl=1h \
  secret_id_ttl=24h secret_id_num_uses=0
bao read -field=role_id auth/approle/role/dental-openbao-snapshot-backup/role-id
bao write -f -field=secret_id auth/approle/role/dental-openbao-snapshot-backup/secret-id
```

Rotate the AppRole secret ID through the secret manager before its TTL expires. The backup job obtains a short-lived token for each run and clears the temporary login response and AppRole inputs from its process environment after login.
