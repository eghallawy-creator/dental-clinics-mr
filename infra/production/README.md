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
