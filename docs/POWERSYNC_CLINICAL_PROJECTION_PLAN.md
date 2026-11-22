# PowerSync clinical projection — production design gate

**Status: proposal only. Not implemented, not approved for patient data.**

This plan is based on the current EF entities in `backend/Dental.Api/Models.cs`.
It is deliberately separate from the synthetic PowerSync E2E test. The current
E2E database contains only `fake_patients`; no production entity is replicated.

## 1. Required topology

Do **not** point the PowerSync replication connection at the full clinical OLTP
database.

Use a dedicated PostgreSQL database (for example `dental_sync`) containing
only approved, denormalized `sync_*` projection tables. The projection writer
must update those rows transactionally with clinical changes or through a
transactional outbox with replay-safe consumers. The PowerSync replication
credential must not be a general application superuser.

Why this boundary matters:

- PowerSync consumes PostgreSQL logical replication. Do not assume ordinary
  API query filters or PostgreSQL RLS alone are a sufficient boundary for the
  replication stream.
- A projection database makes the maximum replicated field set explicit and
  reduces the blast radius of a bad Sync Stream rule or service compromise.
- Use a publication/table/column allowlist for the projection tables only.
- Keep the existing clinic authorization checks in the API as an independent
  control; Sync Stream claim filters are an additional control, not a substitute.

The existing EF model stores tenant identity in `TenantId`, mapped to the
PostgreSQL `ClinicId` column. `ClinicId` on these entities is a
`[NotMapped]` API property. Do not assume it is a physical column in the
current EF tables. The projection schema should use explicit lower-case
snake_case columns such as `clinic_id` to avoid quoted PascalCase identifiers.

## 2. Proposed projection allowlist

The names below are proposed projection table names, not existing EF tables.
Only copy the listed fields; never use `SELECT *`.

| Projection | Source entity | Proposed fields | Explicit exclusions |
|---|---|---|---|
| `sync_patient_summaries` | `Patient` | `id, clinic_id, name, phone, version, updated_at` | `operation_id` unless needed for a reviewed write protocol |
| `sync_appointments` | `Appointment` | `id, clinic_id, patient_id, dentist_id, chair_id, starts_at, ends_at, status, version, cancelled_at` | `reason` (free text) |
| `sync_dental_chairs` | `DentalChair` | `id, clinic_id, name, active` | none beyond tenant metadata |
| `sync_visit_summaries` | `Visit` | `id, clinic_id, patient_id, dentist_id, tooth_fdi, occurred_at` | `clinical_note` |
| `sync_medical_alert_summaries` | `MedicalAlert` | `id, clinic_id, patient_id, category, name, severity, status, version, recorded_at, resolved_at` | `details` (free text) |
| `sync_tooth_findings` | `ToothFinding` | `id, clinic_id, patient_id, tooth_fdi, surface, condition, recorded_at` | `note` |
| `sync_treatment_plan_items` | `TreatmentPlanItem` | `id, clinic_id, patient_id, tooth_fdi, procedure_name, fee_mru, status, version, created_at, updated_at` | author/operation metadata unless separately justified |
| `sync_lab_case_summaries` | `LabCase` | `id, clinic_id, patient_id, author_id, lab_name, case_type, tooth_fdi, shade, fee_mru, status, version, sent_at, due_at, received_at, seated_at, created_at` | `note` |
| `sync_invoice_summaries` | `Invoice` | `id, clinic_id, patient_id, total_mru` | `description` |
| `sync_payment_summaries` | `Payment` | `id, clinic_id, invoice_id, amount_mru, method` | operation metadata unless needed for a reviewed write protocol |
| `sync_staff_directory` | `StaffUser` | `id, clinic_id, name, role, active` | `email_normalized, password_hash` |

### Attachments and images

Do not put `SyntheticPatientImage.PngBytes` (or future patient image bytes)
inside PowerSync rows. Keep binary files in the dedicated encrypted attachment
service/object store. Sync only an opaque attachment ID and reviewed metadata
after access control, encryption-at-rest, signed URL expiry, download
authorization, deletion and backup/restore are implemented. The current
`SyntheticPatientImage` entity is explicitly a prototype and must not be
treated as the production medical-image store.

## 3. Proposed role policy — requires clinic-owner and clinical approval

This is a starting allowlist, not a claim that the policy is already approved.

| Stream | Owner | Dentist | Assistant | Reception | Accountant |
|---|---:|---:|---:|---:|---:|
| Patient demographics | yes | yes | yes | yes | no; separate billing reference only |
| Appointments and chairs | yes | yes | yes | yes | no |
| Visit summaries | yes | yes | limited | no | no |
| Medical-alert summaries | yes | yes | limited safety fields | no | no |
| Tooth findings and treatment plans | yes | yes | limited | no | no |
| Lab-case summaries | yes | yes | limited | no | no |
| Invoice and payment summaries | yes | limited/read-only if approved | no | limited/read-only if approved | yes |
| Staff directory | yes | limited | limited | limited | no |
| Raw attachments / image bytes | separate authorization; never implicit table sync |

The current synthetic E2E test exercises only the patient-demographics decision:
owner, dentist and assistant in clinic A receive clinic A's synthetic row;
clinic B receives only its own; accountant receives no patient-demographics rows.
The API smoke test separately verifies that reception can enroll and obtain a
token, then cannot obtain a new token after staff deactivation.
It does **not** validate the full matrix above.

## 4. Token and Sync Stream contract

Continue using the server-issued short-lived RS256 token. Required claims:

- `sub`: authenticated staff GUID.
- `clinic_id`: clinic GUID resolved from the server-side staff record.
- `role`: server-resolved role, never accepted from a client parameter.
- `device_id`: enrolled device UUID.
- `scope`: explicit PowerSync scope/version.

Each Sync Stream must filter by `clinic_id` and the role allowlist for that
specific projection. Never accept clinic ID or role from a query string or
client-controlled subscription parameter. The service must validate signature,
audience and expiry using the API's public JWKS. The private signing key must
remain server-side.

The existing E2E fixture validates a public-JWKS path and a role-filtered
synthetic stream. It does not yet validate production table names, PostgreSQL
publication settings, production RLS, or every role/stream combination.

## 5. Offline write protocol — separate phase

The current Flutter connector uses `ConnectRequest.downloadOnly`. Keep that
restriction until the write path is designed and tested. Do not enable a
generic upload connector against clinical tables.

Before enabling offline writes, implement:

1. A durable local command queue with a UUID `operation_id`, clinic, staff,
   device, entity ID, expected `version`, command type, payload hash and
   creation time.
2. Server-side authorization on every command: current clinic, role, active
   staff, enrolled/non-revoked device, allowed entity/field and current
   offline-authorization policy.
3. Idempotent .NET command handling: duplicate `operation_id` returns the
   original result and never applies a mutation twice.
4. Optimistic concurrency using the entity `Version`; conflicts must return
   a typed server result and must not silently overwrite newer clinical data.
5. Audit events and reconciliation results, without putting clinical notes or
   secrets into logs.
6. Explicit policies for delete, cancellation, payment, invoice, odontogram
   and treatment-plan conflicts. These are not interchangeable last-write-wins
   records.

## 6. Key, revocation and recovery gates

- Generate a unique data-encryption key per enrolled device and authenticated
  clinic/user context; store key material only in the platform keystore.
- Define key rotation, account recovery, device replacement and encrypted
  backup restoration before real patient data is cached.
- On logout or account/clinic change: stop sync, hard-clear the local database,
  remove local attachment cache, delete the device key according to the
  approved recovery policy, then clear the session.
- A remote revocation cannot instantly erase a device that is disconnected.
  Define a bounded offline lease and what the client may display after expiry.
  Do not promise immediate remote wipe while a device is offline.
- Test corrupted/lost keys, reinstall, restore, stolen-device revocation and
  concurrent sessions on real Android/iOS/Windows release builds.

## 7. Acceptance matrix before clinical rollout

- Two clinics; at least two staff roles per clinic; all role/stream combinations.
- A user cannot see another clinic's rows, even with a forged subscription.
- A role cannot see a stream outside its allowlist.
- Offline read after disconnect and restart, with the same authorized key.
- No plaintext in the main SQLite file, WAL/SHM sidecars, temporary files,
  logs, crash reports or attachment cache.
- Token expiry, device revocation, clinic suspension and staff deactivation.
- Offline write replay, duplicate operation IDs, version conflicts and power loss.
- Backup/restore, key loss, key rotation and attachment authorization.
- Independent security/privacy review and legal approval for medical data.

**Release gate:** keep production clinical PowerSync disabled until the
projection database, role matrix, upload protocol, recovery policy and native
device tests are reviewed and explicitly approved.
