# PowerSync Service — isolated synthetic proof-of-concept

Source reviewed: user-supplied powersync-service.zip (upstream source commit b12e7776fd842c58cc774f3af97eb05ffbdb47c5), Apache-2.0. Its service package version is 1.29.1; the lab image is pinned to that version rather than the mutable latest tag.
Our main Flutter app already depends on `powersync: ^2.6.2` but its lab table is
`Table.localOnly`, deliberately not replicated. This service sandbox is **not**
connected to that app and **not** connected to any dental or clinical table.
It verifies deployment/configuration concepts without exposing personal data.

## Safety boundary

- Source: **separate** `powersync_fake` PostgreSQL; only `fake_events`.
- Storage: separate MongoDB; **never** point either URI at `dental_demo`.
- Network: private Docker network, service loopback-only host port `8088`, forwarded to the image's documented container port `80`.
- Auth: lab-only HMAC key, never reuse the main `DENTAL_JWT_SECRET`.
- Sync streams: only `SELECT ... FROM fake_events`; no patient, appointment,
  lab-case, billing or real medical tables.
- No automatic startup in the main compose. This lab must be started explicitly.
- Do not deploy this configuration publicly, use clinical records, or assume
  it provides encrypted offline medical data. It does not.

## Local trial (requires Docker)

1. Copy `.env.example` to `.env` in this directory.
2. Generate unique secrets for `PS_LAB_DB_PASSWORD` and `PS_LAB_JWT_SECRET`
   and replace the matching password inside `PS_LAB_PG_URI`.
   If a password contains URI-reserved characters, percent-encode it in the URI.
3. From repository root, encode the supplied PowerSync config:

   ```sh
   export POWERSYNC_CONFIG_B64="$(base64 < infra/powersync-lab/powersync.yaml | tr -d '\n')"
   docker compose --env-file infra/powersync-lab/.env \
     -f infra/powersync-lab/compose.yaml \
     --profile powersync-lab up -d
   ```

4. Inspect container logs, service startup and the replication diagnostics.
   A running service is **not proof of a functioning Flutter sync client**.
5. Stop explicitly with `docker compose --env-file infra/powersync-lab/.env
   -f infra/powersync-lab/compose.yaml --profile powersync-lab down`.
   Docker volumes persist; `down --volumes` destroys only fake lab volumes.

The Docker image is pinned to the uploaded source release `1.29.1` rather than the mutable `latest` tag. Before a controlled engineering test or distribution, resolve and pin the immutable image digest as well. The uploaded monorepo's 1,325 source entries were NOT
copied into the dental codebase: use the upstream runtime image as a
replaceable service component. Its own license and upstream dependency notices
remain applicable.

## Engineering gates before real device sync

Implement JWKS-based *per-clinic/per-device* auth, verified clinic RLS and query
filters, read-only replication streams, an authenticated upload queue into the
ASP.NET API with operation IDs, revocation/expiry, SQLCipher-encrypted local
storage with keys in OS keystores, synchronization conflict policy, and verified
offline logout plus deletion. Obtain independent data-protection and medical
security review before permitting real patient data. No endpoint in this PR
issues clinical sync credentials, and no Flutter code enables remote clinical
PowerSync.
