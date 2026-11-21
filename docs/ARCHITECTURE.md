# Architecture — ADR 001

Goal: 200 independent Mauritanian dental clinics, five staff accounts/clinic, Windows/Android/iOS, Arabic/French, dental records, finance and eventual offline operation with controlled inter-clinic sharing.

## System boundaries
1. Flutter: clinical UI, encrypted local DB (future), a durable outbox for updates (future).
2. ASP.NET Core API: identity, role-based permissions, clinic-scoped access.
3. PostgreSQL: central authority; each clinical and financial row carries ClinicId.
4. Object storage: x-rays and PDFs (future).
5. Optional local LAN gateway per clinic (future).
6. Record exchange uses verified patient consent, audit and minimum necessary access (future).

## Strict tenant rules
- ClinicId always originates from validated authentication, never from request body.
- Every patient, encounter, appointment, invoice and payment query filters on ClinicId.
- Financial role has no authority to read clinical notes.
- Add PostgreSQL RLS defense-in-depth and cross-tenant penetration tests before pilot.
- No global patient search, central plaintext patient index or cross-clinic sharing in v1.

## Offline sync (NOT YET IMPLEMENTED)
1. Device creates UUID operation and commits data + queued event in one local encrypted transaction.
2. When online, client sends signed authenticated operations over TLS.
3. Server deduplicates operation IDs, checks session permissions and records audited events.
4. Client pulls changes using stable cursor; conflicts require explicit handling.
5. Clinical note entries are append-only; demographics use version-based conflict detection.
6. Device revocation, clock skew, file uploads, tombstones and retries require further design.

The existing backend demonstrates idempotent patient creation and payments, not complete offline synchronization.
