# Production launch gates — Dental Clinics MR

**Decision: NO-GO for real patient data and public clinical production as of 2026-11-22.**  
This document is an evidence-based release plan, not a declaration that production has been deployed or certified.

## 1. Verified repository baseline

Repository: `eghallawy-creator/dental-clinics-mr`  
Default branch snapshot reviewed: `main` at `90c56cb3f576b1012497978a5e765bb009de03fd`.

| Area | Verified state | Production consequence |
|---|---|---|
| Backend | ASP.NET Core 10; Dockerfile uses the .NET 10 runtime image and a non-root app user | Useful build foundation; not a complete deployment |
| Database | PostgreSQL 17 in `infra/compose.yaml`, bound to loopback for local development | Compose currently starts PostgreSQL only; no production database topology |
| Schema lifecycle | `infra/migrations/README.md` explicitly says there is no production EF Core migration baseline; `EnsureCreated` is Development-only | **Hard blocker:** establish and rehearse a migration baseline before production |
| Health | `/health` returns a static prototype response | No separate liveness/readiness proof or database readiness probe |
| Reverse proxy | `main` has no trusted forwarded-header middleware. PR #62 adds an exact `KnownProxies` allow-list, but remains Draft, untested and dependent on a stable Caddy private IP. | **Hard blocker for proxy deployment:** do not activate Caddy until the PR is reviewed, merged, runner-tested and configured with the actual stable proxy IP. |
| Secrets | Root `.env.example` is a development template | No production secret manager or secret-file integration is configured |
| Backups | `infra/backup/README.md` is a runbook template; no production repository, schedule, or restore target | No disaster-recovery claim is justified |
| Medical files | PR #42 contains the API foundation. PR #60 is closed; PR #62 is the active Draft stacked on #42 and adds Tus/SSE-KMS/ClamAV plus a synthetic OpenBao lab. Its tests and KMS round-trip have not executed. | No production clinical-file service or coordinated DB+object+key restore proof |
| Tenant isolation | PR #43 is the combined RLS path. PR #53 is closed as superseded; PR #59 is the current append-only audit/runtime-role hardening follow-up. | No production tenant-isolation sign-off |
| Sync/mobile | PR #43 wires the encrypted local database/session and first patient-write lane; other clinical tables remain download-only. PR #47 is the mobile QA/release draft. | Do not advertise a complete encrypted offline EHR |
| CI | PR #56 head `7831d14` was rerun at 16:06 UTC; the rerun still completed as failure with an empty job-step list. PR #62 head `63ecdaf` and the earlier #56 attempts also failed before any steps were recorded. The GitHub integration exposes no runner diagnostics/logs for these zero-step jobs. | No successful CI evidence for the release candidate; restore a functioning GitHub-hosted or approved self-hosted runner before any release gate can pass |
| Branch controls | The branches endpoint reports `protected:false` for `main`. The private-repository rulesets API returns HTTP 403 with GitHub's message to upgrade to Pro or make the repository public. | Keep the repository private; upgrade to GitHub Pro/Team/Enterprise, then require PR review and green checks and block force-push/deletion on `main`. |

Relevant stacked Draft PRs observed on 2026-11-22: #31 (RLS release gate), #37 (pgBackRest/Restic), #42 (medical-file API), #43 (combined RLS/subscriptions, based on #31), #47 (mobile QA/release), #54 (CI quality gate), #56 (production readiness), #59 (RLS runtime-role/audit hardening, based on #43), and #62 (Tus/KMS, based on #42). PR #60 is closed. Other feature PRs must be rechecked before release. Stacked PRs must be reviewed in dependency order, not merged independently.

## 2. Target production topology

Use a small, isolated pilot environment first. Evaluate the Nouakchott Data Hub / SDIN national hosting service as the first primary-hosting candidate; the public service page offers hosting at the Nouakchott Data Hub, and official EU/EIB material reports the Tier III data-centre project inaugurated in May 2025. This is a vendor evaluation lead, not a completed contract or an APD approval. Keep the deployment provider and data region configurable until the owner, provider and APD have reviewed the arrangement.

1. Public edge: DNS `api.<approved-domain>` → Caddy on TCP 80/443. Caddy terminates TLS and proxies only to the private API network.
2. API: ASP.NET Core 10 container, non-root, read-only root filesystem where compatible, no public host port, explicit trusted-proxy IPs, and a separate readiness probe.
3. Database: PostgreSQL 17 on a private network and encrypted persistent volume. No public 5432 port. Separate non-superuser runtime role (`dental_app`) from the migration role (`dental_migrator`) and the one-time database bootstrap administrator.
4. Medical objects: private SeaweedFS S3 endpoint; no public bucket or anonymous access. Require encryption at rest, malware scanning, tenant-scoped authorization, checksums, retention and tested restore.
5. Secrets/keys: OpenBao or an approved managed secret manager. Separate database credentials, JWT signing key, object-store credentials, backup password and encryption/KMS keys. Use least-privilege policies and rotation.
6. Recovery: pgBackRest + continuous WAL archive for PostgreSQL; Restic for approved file/object exports and configuration. Store repositories in a separate account and failure domain with versioning and immutability where available.
7. Observability: OpenTelemetry instrumentation → Grafana Alloy/Collector → Prometheus/Grafana, Loki and (when traces are enabled) Tempo; Alertmanager delivers actionable alerts. Keep health data and patient identifiers out of telemetry.

Do not publish PostgreSQL, SeaweedFS filer/S3, ClamAV, OpenBao, Prometheus, Grafana or administrative ports to the public Internet.

## 3. Required application work before enabling the edge

### 3.1 Trusted reverse-proxy headers

The current login rate limiter uses `HttpContext.Connection.RemoteIpAddress`. Behind Caddy, without trusted forwarded-header processing, requests can all appear to come from the same proxy IP. Add `UseForwardedHeaders` before HSTS, rate limiting and authentication, and trust only the exact Caddy address(es). Never clear the trusted-proxy allow-list and accept forwarded headers from arbitrary clients.

Reference pattern (adapt and test against the actual Docker network):

```csharp
using System.Net;
using Microsoft.AspNetCore.HttpOverrides;

var trustedProxyIps = (builder.Configuration["DENTAL_TRUSTED_PROXY_IPS"] ?? "")
    .Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
    .Select(IPAddress.Parse)
    .ToArray();

if (!builder.Environment.IsDevelopment() && trustedProxyIps.Length == 0)
    throw new InvalidOperationException("Production requires explicit trusted proxy IPs.");

builder.Services.Configure<ForwardedHeadersOptions>(options =>
{
    options.ForwardedHeaders =
        ForwardedHeaders.XForwardedFor | ForwardedHeaders.XForwardedProto;
    options.ForwardLimit = 1;
    foreach (var proxyIp in trustedProxyIps)
        options.KnownProxies.Add(proxyIp);
});

// After app.Build(), before UseHsts(), UseRateLimiter(), authentication:
app.UseForwardedHeaders();
```

The Caddy container must have a stable private address matching this allow-list. Do not use `KnownProxies.Clear()` or `KnownNetworks.Clear()` as a shortcut.

### 3.2 Liveness and readiness

Replace the single static health assertion with:
- `/health/live`: process is alive; must not depend on PostgreSQL or object storage.
- `/health/ready`: PostgreSQL connectivity and required schema/migration state are healthy. Return 503 on failure without exposing connection strings, SQL errors or patient data.
- A separate operator-only dependency check for SeaweedFS, ClamAV and backup freshness. Do not make a temporary backup outage restart the API process.

A health endpoint returning HTTP 200 is not proof that the database schema, RLS, storage, backups or clinical workflows are correct.

Reference implementation using the existing Npgsql dependency (register the check in DI and add the `Npgsql` and health-check namespaces):

```csharp
builder.Services.AddSingleton(new DatabaseHealthCheck(connection));
builder.Services.AddHealthChecks()
    .AddCheck<DatabaseHealthCheck>("postgres", tags: new[] { "ready" });

app.MapHealthChecks("/health/live", new HealthCheckOptions
{
    Predicate = _ => false
}).AllowAnonymous();

app.MapHealthChecks("/health/ready", new HealthCheckOptions
{
    Predicate = check => check.Tags.Contains("ready")
}).AllowAnonymous();

public sealed class DatabaseHealthCheck(string connectionString) : IHealthCheck
{
    public async Task<HealthCheckResult> CheckHealthAsync(
        HealthCheckContext context,
        CancellationToken cancellationToken = default)
    {
        try
        {
            await using var db = new NpgsqlConnection(connectionString);
            await db.OpenAsync(cancellationToken);
            await using var command = new NpgsqlCommand("SELECT 1", db);
            await command.ExecuteScalarAsync(cancellationToken);
            return HealthCheckResult.Healthy();
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch
        {
            return HealthCheckResult.Unhealthy("Database unavailable");
        }
    }
}
```

Keep the health endpoints internal or allowlisted at the edge. The readiness check should later include an explicit schema-version/migration check; do not expose exception text or connection details.

### 3.3 Production secrets

Production must not read credentials from committed files or the development `.env.example`. A secret-file provider may load only named files from a mounted secret directory (for example, `/run/secrets/dental_connection_string` and `/run/secrets/dental_jwt_signing_key`) into configuration before the connection string and JWT key are read. Fail startup if a required file is missing, empty or still contains a placeholder. Never log secret values.

Docker Compose file-backed secrets restrict which services receive a mounted file; they are not a substitute for encrypted secret storage, key lifecycle management or a dedicated secret manager. Protect the host and secret source accordingly.

Reference configuration-loading pattern (execute before reading `ConnectionStrings:Default` and `DENTAL_JWT_SECRET`):

```csharp
if (!builder.Environment.IsDevelopment())
{
    var secretDir = builder.Configuration["DENTAL_SECRET_FILES_DIR"] ?? "/run/secrets";

    string ReadRequiredSecret(string fileName)
    {
        var path = Path.Combine(secretDir, fileName);
        if (!File.Exists(path))
            throw new InvalidOperationException($"Required secret file is missing: {fileName}");

        var value = File.ReadAllText(path).Trim();
        if (string.IsNullOrWhiteSpace(value) || value.Contains("REPLACE_", StringComparison.Ordinal))
            throw new InvalidOperationException($"Required secret file is empty or a placeholder: {fileName}");

        return value;
    }

    builder.Configuration.AddInMemoryCollection(new Dictionary<string, string?>
    {
        ["ConnectionStrings:Default"] = ReadRequiredSecret("dental_connection_string"),
        ["DENTAL_JWT_SECRET"] = ReadRequiredSecret("dental_jwt_signing_key")
    });
}
```

Mount only the required secret files into the API container. Keep the database administrator and migration credentials out of the API container entirely. Add tests for missing files, empty files, placeholder values, file permissions and secret rotation before adopting this pattern.

## 4. Edge and HTTPS template

The companion `infra/production/Caddyfile.example` is a reference only. Before activation:
- choose and register the approved domain;
- point A/AAAA records to the production edge;
- allow inbound 80/443 only;
- configure trusted proxy handling in the API;
- validate certificate issuance/renewal and HTTP→HTTPS behavior;
- test from a mobile network and a clean client device.

Caddy can automatically obtain and renew public certificates when the hostname resolves to the server and the required ports are reachable. Do not enable HSTS preload or `includeSubDomains` until every affected hostname is HTTPS-ready.

## 5. Database and migration gates

- Establish a reviewed EF Core migration baseline from the approved PostgreSQL schema. Never use `EnsureCreated` for production.
- Apply migrations using a separate migration identity in a controlled release job, not the API runtime identity.
- Test migrations on both an empty PostgreSQL 17 database and a copy of the previous release schema.
- Test upgrade, rollback/forward-fix, interrupted migration, restore-before-migration and schema-drift detection.
- Confirm RLS is enabled and forced on every tenant-owned table; verify exact policies, role memberships, owner/bypass privileges, SECURITY DEFINER functions, background jobs, raw SQL and every `IgnoreQueryFilters` call.
- The API role must not be superuser, database owner, migration-role member or able to disable RLS.
- No direct public database access. Require TLS and certificate verification for any database connection that crosses a host/network boundary.

## 6. Encryption, files and backups

### PostgreSQL
- Encrypt host data volumes and all off-host backup repositories.
- Enable WAL archiving and continuous archive checks; run pgBackRest full/differential/incremental backups according to the approved retention plan.
- Keep the backup repository outside the database host/account. Use separate credentials, versioning and immutable retention where supported.
- Monitor archive lag, last successful backup, repository capacity and failed checks.

### Medical files
- Use a private S3-compatible endpoint with an explicitly selected and tested server-side encryption mode. The current application draft exercises S3 SSE-KMS using a SeaweedFS KMS provider backed by OpenBao Transit; this lab configuration is synthetic and is not production key management.
- Do not conflate SeaweedFS SSE-KMS with its separate SSE-S3/KEK mode. If SSE-S3 is selected, provision and protect the KEK (for example, WEED_S3_SSE_KEK) through the approved secret manager; every S3 API node that reads those objects must use the same KEK. If SSE-KMS is selected, configure the external KMS provider, key ID, service identity and recovery policy on every relevant S3 API node. In both modes, test old-object decryption after rotation and a key-recovery drill.
- The Tus staging directory must be on a verified encrypted persistent volume outside Development. The application's configuration flag is an operator assertion, not automatic proof of disk encryption.
- Verify the exact SeaweedFS backup path: filer backup/replication to external sinks can decrypt SSE objects before writing the destination, so the destination must provide its own at-rest encryption. Do not assume the source object's SSE metadata automatically protects the external backup copy.
- Keep bucket credentials server-side; no S3 secrets in Flutter.
- Require ClamAV to fail closed; validate MIME/signature, file size, checksums and ownership.
- Complete resumable upload support and orphan-object reconciliation.
- Back up the actual SeaweedFS data and metadata, not only a demo bucket or a database row.
- Prove a coordinated restore of database metadata plus the exact referenced objects and their hashes.

### Restic
- Protect approved file exports, object-store snapshots/exports and deployment configuration; do not use Restic as a substitute for a PostgreSQL-aware physical backup.
- Store `RESTIC_PASSWORD` in the secret manager, never in Git or command history.
- Run `restic check --read-data` on a schedule and restore to a clean host/location.

### Recovery targets

Proposed pilot objectives (owner/clinic must approve and they must be measured):
- Database RPO: ≤ 15 minutes, subject to verified WAL archive lag.
- Full service RTO: ≤ 4 hours on a clean replacement host.
- Single-clinic recovery: separately designed tenant-aware export/restore procedure and tested without exposing another clinic's data.

Important: pgBackRest PITR restores a PostgreSQL cluster, not a single clinic. Per-clinic recovery requires a separate tested logical export/restore process with tenant and referential-integrity checks.

A successful backup command is not a recovery test. Record restore start/end times, target timestamp, backup IDs, hashes, row counts, tenant-isolation results and application smoke-test evidence.

## 7. Monitoring, alerting and incident response

Instrument the API with OpenTelemetry and collect:
- API request rate, error rate, p50/p95 latency and saturation;
- database availability, connections, locks, slow queries and storage;
- WAL archive age/lag, pgBackRest and Restic success/freshness;
- object-store availability/capacity, upload/download errors and ClamAV failures;
- certificate expiry, host disk/inode/memory/CPU and container restarts;
- authentication throttling, repeated denied access, RLS/startup-guard failures and suspicious administrative actions.

Create actionable alerts for API/database outage, sustained 5xx or latency, low disk space, stale backups/WAL, failed restore drills, certificate expiry, object-store/antivirus outage and repeated cross-tenant denials. Every alert needs an owner, severity, runbook and escalation path.

Do not log patient names, phone numbers, diagnoses, clinical notes, radiograph URLs, access tokens, cookies, passwords, request bodies or unredacted query strings. Use metadata-only audit events and restricted, time-limited access to logs. Define retention and deletion for logs, traces and metrics too.

Before launch, document incident triage, containment, credential/key revocation, evidence preservation, recovery, communication and APD/legal notification decisions.

## 8. Security verification

Use OWASP ASVS 5.0 Level 2 as the minimum verification baseline for this sensitive-data application; use selected Level 3 controls where threat modelling identifies high-impact risks. It is a verification checklist, not a certification.

Required release evidence:
- threat model and data-flow/asset inventory;
- independent review of authentication, authorization, tenant boundaries, cryptography, key management and audit;
- secret scanning (Gitleaks or equivalent), dependency/SBOM and image scanning (Trivy), static analysis and license review;
- API DAST (for example OWASP ZAP) on staging;
- negative authorization tests for every role and two or more clinics;
- backup/restore and failure-injection drills;
- load test at expected pilot peak and a documented capacity margin;
- no unresolved Critical/High findings without formally accepted risk and compensating controls.

## 9. Mauritanian privacy and compliance gate

Use Law No. 2017-020 of 22 July 2017 and APD's compliance guide as the starting point; obtain advice from Mauritanian counsel/APD for the actual controller, processor, clinic and hosting arrangement.

Before processing real records:
- identify each clinic as controller or joint controller where applicable, and the platform provider's processor role;
- prepare the processing register: purposes, categories, sources, recipients, access roles, retention, security measures, subprocessors and international transfers;
- obtain a written APD/legal determination of the applicable formalities for the exact clinic and platform roles. Articles 12–15 govern sensitive health data and the permitted bases/conditions for health processing; Article 32 lists prior-formality exemptions (including written consent), while Article 33 establishes the general declaration regime outside Articles 32 and 37 and says the receipt is what permits implementation. Do not treat a consent screen as a substitute for the other legal duties;
- do not enable inter-clinic record exchange until the required APD authorization and legal basis are confirmed;
- identify the physical location of primary data, backups, logs, support access and subprocessors. Assess transfers to each third country under Articles 20–22 and the latest APD deliberations;
- apply APD Deliberation 004/2025 (modified, published 30 April 2026), which publishes the adequate-protection country list and requires prior APD authorization for transfers to countries outside that list;
- apply APD Deliberation 005/2025 (modified, published 30 April 2026): use of foreign cloud services to process personal data requires prior APD authorization under the applicable prior-formality regime, and a transfer-authorization request where the hosting country is not on the 004/2025 list. Being on the adequate-country list does not remove the separate foreign-cloud authorization requirement;
- ensure the foreign-cloud contract includes compliance with Law 2017-020, a cross-border transfer clause, data return at contract end and permanent deletion by the provider after return;
- execute written processor/confidentiality/security agreements with hosting, storage, support and other subprocessors;
- provide clear patient information and implement access, rectification, opposition and deletion requests subject to applicable clinical/legal retention duties;
- approve a purpose-based retention schedule and deletion/backup-expiry procedure;
- train staff and obtain written confidentiality commitments.

APD contact details in its published guide: **contact@apd.mr**, +222 45 25 27 29, Ksar, Nouakchott. Confirm current contact details and applicable procedures directly with APD.

## 10. Pilot and gradual rollout

1. **Pre-production:** synthetic data only; deploy to an isolated staging environment; complete migrations, security tests, storage, backups, alerts and recovery drills.
2. **Acceptance clinic:** only after the legal/APD gate, contracts, patient notices and clinic approval. Start with one clinic and named staff; verify least privilege, daily workflows, printing, backups, support and incident handling.
3. **Controlled pilot:** cap users and records; review access/audit events daily; perform a restore rehearsal; obtain written clinic sign-off.
4. **Expansion:** add clinics in small cohorts only after reviewing availability, support load, security incidents, backup freshness, capacity and tenant-isolation evidence.
5. **Rollback:** keep a tested previous image and database recovery point; define a stop-the-rollout trigger and owner with authority to suspend onboarding.

## 11. Go-live sign-off

The release remains **NO-GO** until all are evidenced and signed:
- [ ] Earlier stacked PRs reviewed in dependency order; exact release commit has all CI checks green.
- [ ] Main branch ruleset requires PR review and required status checks; direct pushes/force pushes are blocked.
- [ ] Production host, region, provider, domain, DNS and network/firewall approved.
- [ ] Production migration baseline and least-privilege roles implemented and rehearsed.
- [ ] RLS and application authorization independently verified.
- [ ] Trusted proxy, TLS, health/readiness and secret-file/secret-manager integration tested.
- [ ] SeaweedFS/KMS/ClamAV/resumable uploads and coordinated object+DB restore verified.
- [ ] pgBackRest PITR and Restic clean-host restores measured; off-host immutable storage active.
- [ ] Monitoring dashboards, alert delivery and incident runbooks tested.
- [ ] ASVS/security assessment and privacy/legal/APD sign-off completed.
- [ ] One-clinic acceptance and rollback exercise signed by the clinic and product owner.

**Do not put real patient data into the current prototype.** This document deliberately does not create a production Compose file or claim a deployable release while the migration baseline, tenant/security gates, medical-file restore, provider, domain and legal approvals are absent.

## 12. Primary references

- [ASP.NET Core 10 hosting and deployment](https://learn.microsoft.com/en-us/aspnet/core/host-and-deploy/?view=aspnetcore-10.0)
- [ASP.NET Core 10 trusted proxy / forwarded headers](https://learn.microsoft.com/en-us/aspnet/core/host-and-deploy/proxy-load-balancer?view=aspnetcore-10.0)
- [Caddy automatic HTTPS](https://caddyserver.com/docs/automatic-https)
- [Docker Compose production deployments](https://docs.docker.com/compose/how-tos/production/)
- [Docker Compose secrets](https://docs.docker.com/compose/how-tos/use-secrets/)
- [PostgreSQL 17 continuous archiving and PITR](https://www.postgresql.org/docs/17/continuous-archiving.html)
- [SeaweedFS server-side encryption](https://github.com/seaweedfs/seaweedfs/wiki/Server-Side-Encryption)
- [OpenBao Transit encryption](https://openbao.org/docs/next/secrets/transit/)
- [OpenTelemetry .NET](https://opentelemetry.io/docs/languages/dotnet/)
- [Trivy container image scanning and SBOM](https://trivy.dev/docs/latest/guide/target/container_image/)
- [OWASP ASVS 5.0](https://asvs.owasp.org/)
- [Mauritania Law 2017-020 — APD copy](https://www.apd.mr/fr/wp-content/uploads/2023/10/Loi-2017-020-sur-la-protection-des-donnees-a-caractere-personnel.pdf)
- [APD prior-formality guidance and forms](https://www.apd.mr/fr/formalites-prealables/)
- [APD compliance guide](https://www.apd.mr/fr/wp-content/uploads/2024/04/Guide-de-conformite-Fr.pdf)
- [APD Deliberation 004/2025 (modified): cross-border transfers and adequate-protection country list](https://www.apd.mr/%D9%85%D8%AF%D8%A7%D9%88%D9%84%D8%A9-%D8%B1%D9%82%D9%85-004-2025%D8%8C-%D9%85%D8%B9%D8%AF%D9%91%D9%84%D8%A9%D8%8C-%D8%AA%D8%AD%D8%AF%D8%AF-%D8%B4%D8%B1%D9%88%D8%B7-%D9%88%D9%82%D9%88%D8%A7%D8%B9%D8%AF-%D8%A5%D8%AC%D8%B1%D8%A7%D8%A1%D8%A7/)
- [APD Deliberation 005/2025 (modified): minimum conditions for foreign cloud services](https://www.apd.mr/%D9%85%D8%AF%D8%A7%D9%88%D9%84%D8%A9-%D8%B1%D9%82%D9%85-005-2025%D8%8C-%D9%85%D8%B9%D8%AF%D9%91%D9%84%D8%A9%D8%8C-%D8%AA%D8%AA%D8%B9%D9%84%D9%91%D9%82-%D8%A8%D8%A7%D9%84%D8%B4%D8%B1%D9%88%D8%B7-%D8%A7%D9%84%D8%AF%D9%86%D9%8A%D8%A7-%D8%A7/)
- [SDIN Nouakchott Data Hub hosting request](https://sdin-website.vercel.app/en/request?service=hosting)
- [EU Delegation: Nouakchott Data Center](https://www.eeas.europa.eu/delegations/mauritania/construction-datacenter-nouakchott-mauritania_en)


## Medical object storage and KMS release gates

The production API must use SeaweedFS SSE-KMS backed by OpenBao Transit; SSE-S3 is only acceptable for the isolated synthetic lab. Before a clinic pilot:

- Deploy OpenBao in HA mode with persistent Raft, TLS, audit devices, restricted administrative access, tested unseal/recovery and independently protected snapshots.
- Provision a dedicated Transit key and a least-privilege SeaweedFS KMS identity. The KMS identity may read key metadata and encrypt/decrypt with the designated key only; it must not create/delete keys or administer OpenBao.
- SeaweedFS 4.54's OpenBao provider obtains its token at initialization and does not renew it in-process. Token expiry alerts and a tested rolling restart with newly issued credentials are mandatory until a reviewed provider version supports renewal.
- Rotate the Transit key and prove that both pre-rotation and post-rotation objects remain readable. Do not delete old key versions until retention and restore tests prove they are no longer required.
- Back up OpenBao Raft snapshots separately from SeaweedFS objects and PostgreSQL. Restore OpenBao first, then object data, then database metadata; verify object hashes and tenant authorization after recovery.
- Tus staging must be outside wwwroot, private to the API service account, and on a verified encrypted persistent volume. TusStagingVolumeEncrypted is an operator attestation, not automatic cryptographic measurement.
- Add per-clinic upload quotas, concurrent-upload limits, orphan reconciliation, malware-scan failure handling and interrupted-upload resume tests before real medical files are enabled.

## Evidence and current blockers

The following are explicit NO-GO items until evidence is attached to the release record:

- GitHub-hosted Actions must allocate a named runner and execute all required steps. A run with runner_id=0 and no executed steps is not a passing or failing application test; it is missing test evidence.
- The private repository needs a plan that supports branch protection. Keep the medical source private; do not make it public to obtain protection.
- The external backup repository, storage region, independent credentials, retention policy and immutable/offline copy must be configured by the operator. The current SeaweedFS/Restic/pgBackRest exercises are synthetic labs, not proof of off-site recovery.
- RPO and RTO must be measured from a clean-host restore, including PostgreSQL PITR, object data, OpenBao keys and a single-clinic data-access check.
- Android/iOS signing certificates, Apple Developer and Play Console accounts, API credentials, physical-device test evidence and store review are still required for release.
- Production DNS, certificates, secret injection, monitoring, alert routing, incident response, privacy/legal review and a signed clinic pilot acceptance are not supplied by repository code and cannot be inferred.

No real patient data may be loaded until every gate above has an owner, test evidence, restore evidence and explicit release approval.


### Reverse-proxy trust boundary

The API processes X-Forwarded-For and X-Forwarded-Proto only from IP literals explicitly configured in ForwardedHeaders:KnownProxies. Assign Caddy a stable private IP on the production network and inject that exact address as ForwardedHeaders__KnownProxies__0. Do not trust an entire public network, use wildcard proxies, or accept forwarded headers from arbitrary clients. If the list is empty, forwarded headers are ignored; HTTPS-only medical upload endpoints therefore fail closed until the proxy address is configured. Keep the API bound to the private application network and do not publish its port directly to the Internet.


## Operator-ready phase-8 supporting documents

The following are execution checklists and assessment templates, not proof that external infrastructure has been provisioned:

- **infra/production/UBUNTU_24_04_HOST_RUNBOOK.md**: Linux host hardening, Docker installation, Docker/UFW firewall caveat, private networks, persistent encrypted storage, logs and update discipline.
- **infra/production/RELEASE_AND_ROLLBACK_RUNBOOK.md**: exact release gates, safe schema-aware rollback and coordinated restore sequence.
- **docs/PILOT_UAT_TEST_PLAN.md**: synthetic two-clinic UAT scenarios covering clinical, financial, files, sync, tenant isolation, performance and recovery.
- **docs/PRIVACY_IMPACT_ASSESSMENT_TEMPLATE.md**: controller/processor mapping, health-data legal basis, APD formalities, international transfers, retention, rights and residual-risk sign-off.
- **tests/test_production_reference.py**: static tests that keep the Caddy example private, preserve the explicit non-deployable state and prevent accidental publication of a production Compose file before separate approval.

The static test command is:

    python3 -m unittest discover -s tests -p "test_production_reference.py" -v

A passing static documentation/configuration check is not a live TLS, host, database, KMS, backup, penetration or UAT result.


## Verified APD cloud and cross-border requirements (official APD texts checked 2026-11-22)

The APD's currently published amended deliberations make an important distinction:

1. **Deliberation 005/2025 (amended; APD page dated 30 April 2026):** public and private controllers using cloud services abroad to process personal data must request prior APD authorization under the applicable prior-formality regime. If the hosting country is not on the country list in Deliberation 004/2025, the cloud request must also include the relevant request for authorization to transfer data abroad.
2. **Deliberation 004/2025 (amended; APD page dated 30 April 2026):** a transfer to a country outside the published adequate-protection list requires prior APD authorization. The list can be updated; verify the destination country against the current official version at the time of procurement.
3. **Foreign-cloud contract clauses:** the APD's amended 005/2025 requires contract terms covering compliance with Law 2017-020, a specific cross-border transfer clause, return of data at contract end, and permanent deletion by the provider after data has been returned.

Therefore, an adequate-country listing does **not** by itself remove the separate prior APD authorization requirement for using foreign cloud services. Assess backups, replicas, object storage, KMS, telemetry and remote support—not only the primary database region. Obtain counsel/APD confirmation for the exact controller, service and data flows before signing or enabling a foreign cloud.

Official APD publications:
- Amended 005/2025: https://www.apd.mr/%D8%A7%D9%84%D9%85%D8%AF%D8%A7%D9%88%D9%84%D8%A9-%D8%B1%D9%82%D9%85-005-2025-%D8%AA%D8%AA%D8%B9%D9%84%D9%91%D9%82-%D8%A8%D8%A7%D9%84%D8%B4%D8%B1%D9%88%D8%B7-%D8%A7%D9%84%D8%AF%D9%86%D9%8A%D8%A7-%D8%A7/
- Amended 004/2025: https://www.apd.mr/%D8%A7%D9%84%D9%85%D8%AF%D8%A7%D9%88%D9%84%D8%A9-%D8%B1%D9%82%D9%85-004-2025-%D8%AA%D8%AD%D8%AF%D8%AF-%D8%B4%D8%B1%D9%88%D8%B7-%D9%88%D9%82%D9%88%D8%A7%D8%B9%D8%AF-%D8%A5%D8%AC%D8%B1%D8%A7%D8%A1%D8%A7/
- APD decisions index: https://www.apd.mr/%D8%A7%D9%84%D9%82%D8%B1%D8%A7%D8%B1%D8%A7%D8%AA/


The read-only host preflight is available at **infra/production/host_preflight.py**. It checks local OS/Docker/Compose state, listening sockets and Docker-published ports, UFW status, time synchronization, memory, free root disk, encryption indicators, fail2ban and automatic security updates. It is a diagnostic snapshot only: it cannot prove provider-level firewall policy, Docker forwarding-chain behavior or Internet reachability. Run an independent external port scan and attach redacted evidence. Synthetic unit tests are in **tests/test_host_preflight.py**.
