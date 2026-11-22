# Ubuntu 24.04 production host runbook

**Status: preparation guidance only — not executed on a server.** This runbook does not authorize production deployment or real patient data. Complete it with the hosting provider and the system owner, then attach command output and approvals to the release record.

## 1. Host and failure-domain design

- Use a dedicated, supported Ubuntu Server 24.04 LTS installation with a minimal package set. Record the image ID, kernel, CPU architecture, firmware, storage layout and patch level.
- Choose CPU, RAM, IOPS, storage capacity and bandwidth from measured staging load plus an agreed growth margin. Do not infer capacity from a developer laptop or a synthetic microbenchmark.
- For a large medical service, a single Docker host is only a pilot topology, not high availability. Design separate failure domains for database, object storage, key management and off-host backups before expanding clinics.
- Keep primary data, replicas, backup copies, logs, support access and telemetry locations in the asset/data-flow register. Obtain APD/legal review before any cross-border processing.
- Enable provider-managed block encryption or LUKS for persistent data volumes before loading data. Record who controls recovery keys and how they are escrowed. Encrypt swap or disable it according to the host threat model.

## 2. OS identity and remote administration

- Create named administrator accounts; prohibit shared operator accounts. Use sudo for privileged actions and record emergency access.
- Require SSH public-key authentication and restrict SSH ingress to a management VPN or approved source IPs. Add MFA at the VPN/bastion layer where available.
- Disable direct root SSH and password authentication only after a second administrator has tested key-based access in a separate session and console recovery is confirmed.
- Before applying SSH changes, back up the configuration, run sshd configuration validation, keep the current session open, test a second session, then reload SSH. Never make an untested remote SSH change.
- Do not expose the Docker socket or remote Docker API. Membership in the docker group is effectively root-equivalent; do not grant it to routine application operators.
- Use a time source with NTP/chrony. Accurate UTC time is required for audit events, token expiry, backup timelines and incident reconstruction.

## 3. Patch and host baseline

- Apply current Ubuntu security updates and maintain an approved maintenance window. Ubuntu unattended-upgrades is suitable for security updates, but automatic reboot must remain disabled until a controlled restart process is approved.
- Do not automatically accept unreviewed third-party repositories or major Docker/PostgreSQL/Caddy upgrades. Pin qualified package versions and schedule upgrade rehearsals.
- Enable AppArmor, install only required packages, remove unused listeners, and maintain host vulnerability and package inventory.
- Use a host firewall with default-deny inbound policy. Public ingress should be limited to TCP 80/443 on the Caddy edge. SSH should be limited to the management network.
- **Docker firewall warning:** published container ports can bypass UFW rules. Enforce and verify filtering in the Docker forwarding path (for example, the supported DOCKER-USER/nftables policy for the selected Docker firewall backend) and run an external port scan after every network change. Do not treat a UFW status listing as proof that Docker-published ports are blocked.
- Re-test firewall policy after Docker Engine upgrades and after changes to Compose networks or published ports.

## 4. Docker Engine and container policy

- Install Docker Engine and the Compose plugin from Docker's official Ubuntu APT repository using its signed repository/keyring instructions. Do not pipe an unverified convenience script into a root shell.
- Record and pin the Engine, containerd, Buildx and Compose plugin versions that passed staging. Upgrade them through a change window with a rollback path.
- Run application containers as non-root, drop Linux capabilities not required, use read-only root filesystems where compatible, apply CPU/memory/PID limits, and retain Docker's default seccomp/AppArmor protections unless a documented test proves an exception is required.
- Use immutable image digests for release deployments; never deploy a floating latest tag. Generate an SBOM and scan application and infrastructure images before promotion.
- Protect /var/run/docker.sock as a privileged control plane. Do not mount it into application, monitoring or CI containers.
- Keep application source code out of writable bind mounts in production. Persist only the explicitly approved data directories.

## 5. Network layout and exposure

| Component | Network | Public exposure |
|---|---|---|
| Caddy HTTPS edge | Public edge + private app network | TCP 80/443 only |
| ASP.NET Core API | Private app network | None; Caddy only |
| PostgreSQL 17 | Private database network | None |
| SeaweedFS S3/filer | Private object network | None |
| OpenBao | Private key-management network | None; operator access through VPN |
| ClamAV | Private service network | None |
| Prometheus/Grafana/Loki/Tempo | Private operations network | None; VPN/SSO only |
| Backup worker/repository | Separate host/account/failure domain | No public administration endpoint |

Do not publish PostgreSQL 5432, API 8080, SeaweedFS S3/filer/master/volume ports, OpenBao, ClamAV, Prometheus, Grafana or administrative ports to the Internet. The API must not be directly reachable around Caddy.

Assign Caddy a stable private address and configure the API to trust only that exact address for forwarded headers. Confirm that no client can reach the API from a path that bypasses Caddy. Never accept arbitrary X-Forwarded-For or X-Forwarded-Proto values.

## 6. Persistent data, keys and secrets

- Use separate persistent encrypted volumes for PostgreSQL, SeaweedFS, OpenBao Raft and temporary upload staging. Keep Tus staging outside the web root and restrict it to the API service identity.
- Verify encryption at the block/device layer on the actual mounted volume. A configuration flag or operator checkbox is not cryptographic evidence.
- Use OpenBao or an approved managed secret manager for database runtime credentials, migration credentials, JWT signing keys, object-store identities, backup passwords and KMS material. Keep each identity least-privileged and separately rotatable.
- Never put production values in GitHub Actions variables visible to untrusted pull requests, committed .env files, container image layers, command-line arguments or logs.
- Compose file-backed secrets are mounted files, not a complete encrypted secret-management/key-lifecycle service. Protect the host-side source files and prefer the approved secret manager for production.
- Record key owners, rotation windows, recovery material, revocation procedures and the dependency order for restoring OpenBao, encrypted objects and database metadata.

## 7. HTTPS edge and DNS

- Register an approved domain and create A/AAAA records only after the host's static public IP and owner are confirmed. Remove stale AAAA records if IPv6 is not routed and firewalled correctly.
- Allow TCP 80/443 to Caddy for ACME validation and HTTPS. Validate automatic certificate issuance and renewal in staging.
- Keep the Caddy access log disabled until query strings, headers and request metadata have a tested PHI-redaction policy. Do not log request bodies.
- Keep HSTS conservative. Do not enable preload or includeSubDomains until every affected hostname is HTTPS-ready and the owner accepts the irreversible browser-cache implications.
- Confirm the API sees the original HTTPS scheme and client IP only through the trusted Caddy address. Verify login throttling from two distinct client addresses.

## 8. Logs, monitoring and backups

- Send structured application and host logs to a restricted operations sink. Exclude patient names, phone numbers, dates of birth, diagnoses, clinical notes, radiograph/document URLs, request bodies, bearer tokens, cookies, passwords and raw SQL parameters.
- Configure log retention, access review, tamper protection, time synchronization and secure deletion. Keep operational metrics low-cardinality and free of patient identifiers.
- Alert on host disk/inodes, memory/CPU pressure, container restarts, API/database availability, certificate expiry, WAL archive lag, stale/failed backups, object-store capacity, malware-scan failures, KMS token expiry and failed restore drills.
- Store PostgreSQL physical backups/WAL and medical-object backups in a separate failure domain with separate credentials and encryption. A backup on the same host is not disaster recovery.
- Test a clean-host restore of PostgreSQL, SeaweedFS objects and OpenBao keys together. Verify object SHA-256, tenant access boundaries, application health and measured RPO/RTO.

## 9. Update and restart discipline

1. Build once in CI; record the source commit, image digest, SBOM and vulnerability scan.
2. Deploy the exact image digest to isolated staging and run migration, API, tenant-isolation, sync, upload, restore and UAT suites.
3. Confirm a fresh verified backup and a tested rollback/recovery point before production change approval.
4. Apply schema changes using the dedicated migration identity in a controlled job. The API runtime identity must never own schema objects or run production EnsureCreated.
5. Deploy the new API image, verify liveness/readiness, synthetic smoke tests, metrics and logs, then observe the agreed stabilization window.
6. If a release fails, stop rollout. Revert the application image only when the database schema is backward-compatible; otherwise use a reviewed forward fix or restore to an isolated recovery target under the incident plan.
7. Record who approved, what changed, the start/end time, evidence, outcome and any follow-up.

## 10. External prerequisites and evidence

The following cannot be completed from GitHub alone:

- Dedicated Linux host/VM, provider contract, static IP, storage and firewall control.
- Domain registration, DNS A/AAAA changes and ACME reachability.
- Provider disk-encryption evidence and recovery-key custody.
- OpenBao/managed KMS deployment, unseal/recovery, policies and production keys.
- Off-host backup account/bucket, immutability/versioning, credentials and restore target.
- Monitoring endpoint, alert receiver, on-call owner and escalation contact.
- APD/legal approvals, clinic contracts and signed pilot acceptance.

Attach redacted outputs only. Never attach secrets, patient data, private keys or unredacted logs.

## Official operator references

- Docker Engine on Ubuntu: https://docs.docker.com/engine/install/ubuntu/
- Docker production Compose: https://docs.docker.com/compose/how-tos/production/
- Docker Compose secrets and their file-mount model: https://docs.docker.com/compose/how-tos/use-secrets/
- Docker firewall behavior: https://docs.docker.com/engine/network/packet-filtering-firewalls/
- Ubuntu automatic updates: https://ubuntu.com/server/docs/how-to/software/automatic-updates/
- Ubuntu OpenSSH server: https://ubuntu.com/server/docs/how-to/security/openssh-server/
- Caddy automatic HTTPS: https://caddyserver.com/docs/automatic-https
- ASP.NET Core forwarded headers: https://learn.microsoft.com/en-us/aspnet/core/host-and-deploy/proxy-load-balancer?view=aspnetcore-10.0
- PostgreSQL 17 continuous archiving/PITR: https://www.postgresql.org/docs/17/continuous-archiving.html
