# Production operations and disaster recovery runbook

**Reference runbook only — no production host is provisioned.** Execute first in isolated synthetic staging. Replace every example value with reviewed environment-specific values before use.

## 1. Target service boundaries

- Edge: Caddy; public TCP 80/443 only.
- API: ASP.NET Core 10; private application network; non-root; no public host port.
- PostgreSQL 17: private database network; encrypted volume; no public 5432.
- SeaweedFS S3/filer: private storage network; SSE-KMS via OpenBao Transit.
- Tus staging: encrypted persistent volume, private to API service identity, outside web root.
- ClamAV: private scanning network; fail closed when unavailable.
- OpenBao: HA Raft, TLS, audit device, restricted admin access and separately backed-up snapshots.
- Recovery: pgBackRest + continuous WAL archive for PostgreSQL; Restic for approved exports/configuration; object and KMS recovery tested together.
- Observability: OpenTelemetry collector, Prometheus/Grafana, Loki and Alertmanager. Tempo only if traces are approved and adequately redacted.

Never expose database, object-store, ClamAV, OpenBao, metrics or admin ports to the public Internet.

## 2. Release procedure

1. Confirm signed change request, exact source commit, SBOM and immutable image digests.
2. Verify CI checks ran on allocated runners; runner_id=0 or zero-step jobs are missing evidence.
3. Verify secret scanning, dependency/image scans, DAST and security review.
4. Confirm recent successful pgBackRest backup, WAL archive health, Restic snapshot and object/KMS restore status.
5. Confirm migration was rehearsed on empty and previous-release schemas. Use the separate migration identity only.
6. Drain traffic or enter approved maintenance mode where required.
7. Deploy the immutable API image; do not use floating tags such as latest.
8. Apply only reviewed forward-compatible migrations using the migration job. Never run EnsureCreated in production.
9. Verify /health/live and /health/ready, then synthetic smoke checks and tenant-isolation probes.
10. Verify TLS, rate limiting, log redaction, object upload/download, ClamAV and KMS.
11. Observe dashboards and alerts during the agreed soak window.
12. Record operator, time, commit, image digest, migration version and result.

If readiness, tenant isolation, KMS, backups or core smoke checks fail, stop rollout and follow the approved rollback/recovery plan.

## 3. Secrets and key custody

- Use OpenBao or an approved managed secret manager; do not put secret values in Git, issue comments, CI logs or shell history.
- Separate API runtime DB credentials, migration DB credentials, DB bootstrap admin, JWT signing key, SeaweedFS service identity, OpenBao Transit token, pgBackRest credentials and Restic password.
- API runtime identity must not be DB owner, superuser, BYPASSRLS or member of migration/admin roles.
- Grant only named secret paths and operations. Require MFA for human administrative access.
- Rotate credentials with overlap: provision new identity, test it, switch consumers, verify, then revoke old identity.
- Keep key-recovery material separately from the system it protects. Test recovery, not just rotation.
- Never delete old Transit key versions while retained backups/objects may depend on them.
- SeaweedFS 4.54 OpenBao provider token does not renew in-process: alert on expiry and perform controlled rolling restarts with renewed credentials until a reviewed provider supports renewal.

## 4. Network and HTTPS

- Assign Caddy a stable private IP and configure that exact address in ASP.NET Core ForwardedHeaders:KnownProxies.
- Do not trust arbitrary forwarded headers, whole public networks or wildcard proxy ranges.
- API ingress accepts traffic only from Caddy and required private health/operations networks.
- Caddy obtains/renews certificates only after approved domain DNS and inbound 80/443 are configured.
- Test HTTP-to-HTTPS redirect, certificate renewal, TLS configuration and mobile-network access.
- Do not enable HSTS preload/includeSubDomains until every affected hostname is HTTPS-ready.
- Block all direct public access to PostgreSQL, SeaweedFS, OpenBao, ClamAV, monitoring and admin ports.

## 5. Database operations

- Monitor connection count, transaction age, locks, replication/archive lag, disk and autovacuum.
- Alert on migration drift, failed migration, unexpected superuser/BYPASSRLS role, disabled/unenforced RLS or runtime-role privilege expansion.
- Apply migrations in a controlled job with a separate identity. API startup must not mutate production schema.
- Before destructive changes, capture and verify the required backup and define forward-fix/restore strategy.
- Keep PostgreSQL TLS certificate verification enabled for connections crossing hosts or networks.

## 6. Backup and recovery

### PostgreSQL

- Enable archive_mode and pgBackRest archive-push; validate stanza/check before first backup.
- Run approved full/differential/incremental schedule and continuously archive WAL.
- Store repository in a separate account and failure domain with independent credentials, encryption and immutable/offline retention where supported.
- Monitor last successful backup, WAL archive age/lag, repository capacity and pgBackRest check.

### Objects and keys

- Back up SeaweedFS data and metadata using the verified supported method. Confirm whether the selected path decrypts SSE objects before export; encrypt the destination independently.
- Back up OpenBao Raft snapshots separately and protect their recovery keys/credentials independently.
- Restic protects approved file/object exports and configuration; it does not replace pgBackRest.
- Preserve object metadata, tenant ownership, checksums and encryption key references.

### Restore order and validation

1. Provision isolated clean recovery host and private networks.
2. Restore OpenBao Raft state and prove Transit key access.
3. Restore SeaweedFS metadata and object data.
4. Restore PostgreSQL to the approved PITR target.
5. Restore application configuration and immutable images.
6. Verify object decryptability and SHA-256 against stored metadata.
7. Run tenant-isolation checks and synthetic API smoke tests.
8. Record elapsed time, PITR timestamp, backup IDs, object counts, hashes, row counts and errors.

A PostgreSQL PITR is cluster-level. Single-clinic recovery needs a separate tenant-aware export/restore workflow with referential-integrity and isolation checks; never imply pgBackRest restores one tenant by itself.

Proposed pilot targets from the launch-gates document (not yet measured or approved): DB RPO <= 15 minutes and full service RTO <= 4 hours. Report measured results, not target values, as achieved RPO/RTO.

## 7. Monitoring and alert response

Required alerts with owner, severity, runbook and escalation:
- API or PostgreSQL unavailable; elevated 5xx; p95 latency/SLO breach.
- DB saturation, long locks, low disk/inodes or memory pressure.
- WAL archive lag, stale/failed pgBackRest or Restic backup, failed restore check.
- SeaweedFS unavailable/full; upload errors; ClamAV down or scan failures.
- OpenBao quorum/seal/audit failure, Transit token expiry, KMS errors or key-rotation failure.
- TLS certificate expiry, unexpected container restart, unauthorized port exposure.
- Authentication throttling, repeated authorization denials, RLS guard failure and privileged admin actions.

Logs must exclude patient names, phone numbers, diagnoses, clinical notes, radiograph URLs, request bodies, tokens, cookies, passwords and unredacted query strings. Audit events are metadata-only and access to logs is restricted and time-limited.

## 8. Incident response

1. Declare incident severity and appoint incident commander.
2. Preserve relevant security/audit evidence without copying unnecessary clinical data.
3. Contain: disable compromised account/device, revoke credentials/tokens, isolate affected service or tenant, block malicious ingress.
4. Protect key material; do not destroy evidence or rotate keys without a recovery plan.
5. Assess scope, tenant impact, data integrity and whether personal data was accessed or disclosed.
6. Engage clinic controller, processor, counsel and APD according to the applicable legal notification requirements and timelines.
7. Recover from known-good images and verified backups; run tenant-isolation and integrity checks.
8. Communicate status through approved channels; document timeline, decisions, impact and remediation.
9. Conduct post-incident review and update controls/runbooks.

## 9. Mauritania legal and privacy gate

Before any real personal/health data processing, obtain local legal/APD advice on Law 2017-020, the controller/processor allocation, prior formalities, sensitive-data requirements, data-subject notices/rights, retention, security, incident notification and any international transfer or foreign cloud use. Review APD Deliberations 004/2025 and 005/2025 and confirm current requirements directly with APD. A data-centre location or vendor marketing claim is not an APD authorization.

## 10. Operator handover checklist

- [ ] Named primary and secondary on-call operators.
- [ ] Provider contract, data-region statement, subprocessor list and SLA.
- [ ] Domain registrar and DNS access under controlled accounts.
- [ ] Firewall/network diagram and approved port matrix.
- [ ] Secret manager ownership, MFA, recovery and rotation procedures.
- [ ] PostgreSQL migration and role inventory.
- [ ] OpenBao quorum, audit, Transit key and snapshot recovery.
- [ ] SeaweedFS backup/restore and object-integrity evidence.
- [ ] pgBackRest PITR and Restic clean-host restore evidence.
- [ ] Dashboards, alert routes, log retention and redaction checks.
- [ ] Incident contacts, APD/legal escalation and breach playbook.
- [ ] Signed UAT, clinic acceptance, privacy/security approval and rollback authority.

**Do not run this runbook against live clinics until the release owner has converted it into an approved, environment-specific procedure and every launch gate is evidenced.**
