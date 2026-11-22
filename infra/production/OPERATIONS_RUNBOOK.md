# Phase 8 — operator playbook (not a deployment authorization)

**Status: STAGING/PLANNING only, 2026-11-22. Real patient data prohibited.** This runbook does not provision a host, domain, firewall, container registry, external KMS or backup repository. Do not enable an Internet-facing API from this file until `docs/PRODUCTION_LAUNCH_GATES.md` has been independently approved and the required application PRs are merged and tested. No Vercel/PWA hosting is part of the target.

## Ownership and layout

- Platform owner: appoint security lead, clinical owner, backup/recovery operator, release manager and APD/legal reviewer; record on-call contacts privately, outside Git.
- Linux: supported LTS, patched and reboot policy defined, SSH keys only, MFA on bastion/VPN, deny-by-default firewall, no password root login, disk encryption, auditd/journald retention and tested system restoration. Validate unattended package updates in *staging* before scheduling production.
- Network: only approved Caddy edge receives inbound 80/443; SSH only from a VPN/bastion. PostgreSQL 5432, OpenBao, SeaweedFS, ClamAV, synchronization endpoints, Prometheus, Alertmanager and Grafana are private. Distinct trusted proxy IP configured in ASP.NET, with header spoof tests.
- Image supply chain: pin images by digest after SBOM/license and vulnerability review; separate build and runtime credentials, signed artifacts, no `latest` tag for production, immutable release SHA. Never build or push with medical data inside the image.
- Data: PostgreSQL 17 runtime role separate from migration/bootstrap owners; FORCE RLS on tenant tables; schema migration baselines, audit immutability, encrypted disks; SeaweedFS S3 encryption with OpenBao KMS, private staging upload volume, ClamAV fail-closed scanning.
- Keys: allocate per-service scoped secrets from OpenBao/approved vault; store nothing in Git or command history; document key recovery, rotation, revocation and escrow. Docker Compose file secrets are *mounting*, not KMS or automatic at-rest encryption.
- Sync: restrict clients to scoped clinic/device tokens and approved tables; verify reconnect, conflict resolution, revocation and encrypted device storage. No production offline EHR claim before negative tests.
- Monitoring: capture metadata-only request failures, 5xx counts, latency, DB connectivity, WAL backlog, backup freshness, certificate expiry, upload and antivirus status, and disk/inodes. No patient name, phone, query strings, tokens, diagnosis, or request bodies in logs/traces/alerts.

## Staging acceptance sequence

Run the read-only host preflight first. It checks Docker-published ports as well as listening sockets, but it cannot prove provider firewalls, Docker forwarding-chain policy or external reachability. Follow the Ubuntu host runbook and perform an independent external port scan after every firewall/network change.

1. **Inventory**: record server region, subprocessor chain, public and private IPs, volume encryption evidence, hostname/DNS, network diagram and custody of keys (never commit credentials). Choose a provider only after hosting questionnaire and legal review.
2. **Build**: pin/rebuild API and mobile artifacts at an approved commit SHA; run unit, integration, RLS, auth/role, dependency, SBOM, SAST and image-scan jobs. Capture real job links and logs; a job with zero runner steps is not a passing test.
3. **Migrate**: dry-run approved EF schema baseline against clean PostgreSQL 17 and previous-version clone; check schema drift, role isolation, fail/rollback/forward-fix and backup-before-migrate. Never use `EnsureCreated` in production.
4. **Edge**: test Caddy `validate` in staging, exact known-proxy IP handling, forged `X-Forwarded-*` rejection, HTTP→HTTPS and public certificate issuance + renewal. Check from iPhone over mobile network. Only expose Caddy 80/443.
5. **Key and object tests**: create FAKE object with known SHA-256, upload interrupted chunks, ClamAV test fixture, then verify decrypt/read after simulated KMS rotation and file/DB metadata restore. Test denied cross-clinic read, failed KMS and failed AV (both fail closed).
6. **Recovery**: pgBackRest base backup + WAL archiving, restore to isolated clean PG and PITR at requested timestamp; restore actual SeaweedFS data *and metadata*, approved Restic exports, KMS key/snapshot recovery; reconcile hashes and clinic-scoped permissions. Measure actual RPO/RTO. Single-clinic logical restore is separate and cannot be claimed from cluster PITR.
7. **Observability**: fire each configured test alert to on-call staging channel, confirm deduplication, escalation, silencing expiry, and redaction. Review no real patient data in traces/logs.
8. **Performance / failure**: load test FAKE scenario at agreed expected pilot concurrency and 2× bursts; record p50/p95/p99, 429/5xx, CPU/RAM, DB locks and saturation. Kill API container, deny DB network, fill synthetic disk, interrupt file upload and sever backup route; verify recovery without cross-clinic leakage.
9. **Update**: rehearse signed release to staging, health checks, migration and compatible mobile app rollout; rehearse restoring previous application when schema permits, otherwise use approved forward-fix + restored snapshot. Prove backups before update and replay queued writes safely.
10. **UAT and sign-off**: use `PILOT_UAT.md` with imaginary people, two FAKE clinics, named clinical/business reviewers; resolve Critical/High findings; obtain APD/legal determination and controller/processor agreements before any real records.

## Operator commands (examples; do not run on live clinics)

```sh
# Run the non-mutating baseline checker; attach its JSON output to staging evidence:
python3 infra/production/host_preflight.py --json

# Read-only host inventory; ensure you are on a designated synthetic staging host:
uname -a
findmnt -no SOURCE,FSTYPE,OPTIONS /
lsblk -f
docker version
docker compose version
ss -lntup

# Validate configuration offline only after Caddy is installed:
caddy validate --config infra/production/Caddyfile.example --adapter caddyfile

# Check the local evidence bundle; command does not deploy or grant approval:
python3 scripts/verify_release_evidence.py --manifest infra/production/release-evidence.example.json
```

Expected: the checked-in release-evidence template **fails** with nonzero status. Store actual evidence privately with references/hashes, never credentials, radiographs or patient records. A structurally complete manifest is not a production approval.

## Operating cadence and incident management

- Daily: on-call heartbeat, API/DB/storage/KMS health, WAL archival and object backup age, disk/inodes/certificates; investigate alerts before sign-off.
- Weekly: access review, vuln scans, test alert, offsite backup `check`, sample redaction audit and security updates in staging.
- Monthly/after material change: isolated restore drill, one clinic-access negative test, secret/key rotation rehearsal, outage tabletop and capacity trend; retain evidence.
- Incident: assign commander and severity; contain/revoke access, preserve metadata-only logs, recover from *verified* backups on isolated infrastructure, get legal/APD advice on notification, document decision and corrective actions.

## Unresolved external inputs

Host/contract + physical data region; approved DNS domain and TLS reachability; service account and private network; encrypted volumes and offsite retention; external secret manager and immutable backup target; staffed on-call/alert routes; actual UAT clinic reviewers; counsel/APD determination. No values or external actions are assumed configured.
