# Production infrastructure reference

**Status: not deployable yet.** These files are a release reference, not a production environment. Do not use real patient data.

- `Caddyfile.example` shows the intended HTTPS edge for the API.
- There is intentionally no `compose.production.yaml` yet: the repository has no production EF Core migration baseline, no verified runtime/migrator role split, no trusted-proxy middleware, and no production-ready medical-object backup/restore contract.
- Do not expose PostgreSQL, SeaweedFS, ClamAV, OpenBao, Prometheus or Grafana ports publicly.
- Do not commit a real `.env`, secret, certificate, private key, patient data or production connection string.
- The API must implement and test trusted forwarded headers with an explicit Caddy IP allow-list before this proxy template is activated. Otherwise the login rate limiter sees the proxy address rather than the real client.
- The production environment must use a dedicated secret manager and separate credentials for API runtime, migrations, object storage and backups.
- Read `docs/PRODUCTION_LAUNCH_GATES.md` for the verified baseline, legal requirements, backup/restore targets, security checks and sign-off checklist.

Caddy HTTPS prerequisites: approved public domain, correct DNS A/AAAA records and inbound TCP 80/443. Validate the configuration and certificate renewal in staging before production.

## Implemented phase-8 staging aids (no production deployment)

- `compose.synthetic.yaml`: explicitly Development-mode, fake-data Docker sandbox (API bound to 127.0.0.1:18080; database has no host-published port). Requires local throwaway values `DENTAL_SANDBOX_DB_PASSWORD` and `DENTAL_SANDBOX_JWT_SECRET` (32+ bytes); never use on a public host or with real records.
- `OPERATIONS_RUNBOOK.md`: Linux/Docker, network isolation, secret/KMS controls, backup/restore, observability, performance, failure and upgrade rehearsals.
- `PILOT_UAT.md`: 24 synthetic clinical, financial, mobile, security, localization and disaster-recovery acceptance cases.
- `alerts.example.yml`: undeployed Prometheus alert reference. Required exporter metrics, alert routing and Promtool validation are still pending.
- `release-evidence.example.json`: deliberately incomplete evidence record. `scripts/verify_release_evidence.py` validates proof file boundaries, reviewer/timestamps and SHA-256 hashes while always refusing authorization of patient data. `scripts/test_verify_release_evidence.py` has synthetic unit tests. The CI workflow exercises both the validator and the deliberate block.

On a designated **local, non-public, fake-data-only** machine, first export random throwaway sandbox credentials outside Git and run:

```sh
docker compose -f infra/production/compose.synthetic.yaml --profile sandbox config
docker compose -f infra/production/compose.synthetic.yaml --profile sandbox up --build
curl --fail http://127.0.0.1:18080/health
```

The sandbox has no HTTPS and no trusted-proxy gate and therefore is **not** a deployment candidate. No GitHub Action, Compose stack, Prometheus alert, KMS, external backup or production domain is claimed as running. Document and secure external resources separately before proceeding.


## Additional phase-8 operator and approval artifacts

- **UBUNTU_24_04_HOST_RUNBOOK.md**: Ubuntu host, SSH, Docker, firewall, storage, key and update hardening. Preparation guidance only; no host has been configured.
- **host_preflight.py**: read-only host audit for Ubuntu LTS, Docker/Compose, UFW, NTP, memory/disk, encryption evidence, SSH exposure, listening sockets and Docker-published ports. It does not install, deploy or approve production; Docker forwarding and upstream firewall policy still require an external scan.
- **RELEASE_AND_ROLLBACK_RUNBOOK.md**: controlled release, migration, rollback and recovery sequence.
- **docs/PILOT_UAT_TEST_PLAN.md**: detailed synthetic two-clinic acceptance matrix.
- **docs/PRIVACY_IMPACT_ASSESSMENT_TEMPLATE.md**: Mauritanian health-data and cross-border processing assessment for counsel/controller/APD review.
- **tests/test_production_reference.py** and **.github/workflows/production-reference.yml**: static checks for the reference boundary only; they do not test live infrastructure or clinical functionality.

Run the static checks from the repository root:

    python3 -m unittest discover -s tests -p "test_production_reference.py" -v

These artifacts do not replace the existing synthetic sandbox, evidence validator, operational playbook or UAT matrix. They do not change the NO-GO decision.

Run and test the read-only host preflight from the repository root:

    python3 infra/production/host_preflight.py --json
    python3 -m py_compile infra/production/host_preflight.py
    python3 -m unittest discover -s infra/production -p "test_host_preflight.py" -v

A host result is not a production go-live decision; all application, privacy, KMS, restore, provider and clinic gates remain mandatory.


- **host_preflight.py** is a read-only host snapshot checker. It inspects OS, Docker/Compose, listening sockets, Docker-published ports, UFW status, NTP, memory, disk, encryption indicators and update controls. It cannot prove provider firewalls or external reachability; follow it with an external port scan.
- **tests/test_host_preflight.py** adds synthetic parser and policy unit tests. The production-reference workflow runs these tests, but GitHub runner allocation is currently blocking execution.
