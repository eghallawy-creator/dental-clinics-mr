# Production preparation / تهيئة التشغيل

No server, domain, hosting country or public deployment has been selected for this integration. This runbook is preparation; it is not evidence of a configured production service.

## Runtime boundaries

Run the API image as its non-root `APP_UID`. Put it behind a maintained TLS proxy; expose only the proxy's HTTPS port. PostgreSQL, SeaweedFS administration/S3 and ClamAV must remain on private networks. Keep storage buckets private and never return presigned public medical-file links. Verify the configured S3 server actually confirms AES256 encryption, and exercise scanner outage/malware failure cases.

Outside Development, `/api/v1` rejects requests whose effective scheme is not HTTPS. When TLS terminates upstream, configure `DENTAL_TRUSTED_PROXY_IPS` with the explicit IP addresses of your one-hop proxy. Forwarded headers are disabled when this setting is absent, accept only those peers when configured, and never trust arbitrary client-supplied forwarding headers. Ensure the proxy overwrites incoming forwarding headers. API responses default to `no-store`; the public JWKS endpoint deliberately overrides that with a short public cache lifetime.

Runtime configuration uses only `dental_app`. Provision database roles, schema and database-held HMAC key separately. Do not mount root/migrator credentials into the API container. Use the [migration runbook](../infra/migrations/README.md) and verify backup recovery before an upgrade. Do not enable Development or demo bootstrap in production.

Mount RSA private keys as owner-readable secret files, distinct from API JWT, RLS HMAC, device-envelope and backup keys. The client must independently receive the trusted offline-lease public JWK. Record key ownership, recovery and rotation procedures, and rehearse them before release. Do not include credentials in image layers, Git, crash reports or request logs.

## Health and monitoring

- `GET /health`: process liveness. It deliberately does not query medical data or the database.
- `GET /health/ready`: runtime database connection check with a three-second overall deadline. Returns 200/503, `Cache-Control: no-store`, and no exception or connection details. It complements the startup RLS guard; it does not replace a privilege audit.
- Probe readiness on the private service network and remove an unhealthy instance from routing. A failed database connection should not trigger destructive automatic migrations or data recreation.
- Monitor HTTP latency/5xx/429, database connections/locks/storage, certificate expiry, ClamAV signature freshness and scan failures, object-store errors, and backup freshness/restore results. Configure an actual alert destination and test delivery; no alert recipient is configured by this repository.
- Retain metadata-only audit events under reviewed access/retention rules. Prohibit authorization headers, request bodies, clinical notes and filenames containing patient identities in general access logs.

## Deployment rehearsal and rollback

1. Record the release commit, image digests, dependency versions, approved hosting location and responsible operator.
2. Restore a verified backup into an isolated environment and run migration, RLS and API acceptance suites there.
3. Plan a controlled write pause or another proven DB/object-store consistency boundary. Capture the coordinated backup manifest and verify its exact snapshot references.
4. Apply reviewed migrations under the migrator identity, then remove those credentials from runtime. Start the API only after startup privilege/RLS validation succeeds.
5. Test readiness, both clinic identities, each role, file scan/download, device revocation, and a full recovery path with synthetic records.
6. On failure, stop traffic and use the rehearsed release/database/file restore plan. An EF downgrade can remove policies or data; do not run it automatically during an application restart. Existing installations created with EnsureCreated need an explicit baseline reconciliation first.

This sequence has not been executed against a production server. The owner must supply the selected environment and domain; clinical/privacy and operating acceptance must have real evidence before patient data or public launch.
