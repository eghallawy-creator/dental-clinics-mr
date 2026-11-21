# Dentist and chair scheduling — Apexo-informed implementation

## Source review and license boundary

A user-supplied `apexo-source.zip` was inspected for workflow requirements. It is the
Apexo Flutter/PocketBase application, under **GNU GPL-3.0** (Apexo's
`LICENSE.md`). Its appointment workflow supports multiple operators
and a patient-centric appointment history.

**No Apexo source code, binaries, assets, Firebase files or credentials were
copied into Dental Clinics MR.** This feature is an original .NET/Flutter
implementation of provider and dental-chair allocation concepts. Copying
Apexo GPL code into a distributed product would require a separate legal and
license-compliance decision. Its PocketBase backend is not part of our system.

## Added workflow

- The clinic owner can add treatment chairs from the Arabic appointment screen.
- Owner can provision a dentist using the existing staff-management screen.
- Staff with booking permission can see **only active dentists and chairs in
  their authenticated clinic** through `GET /api/v1/scheduling/resources`.
- The Flutter booking dialog defaults to the first available dentist and chair
  when configured. It warns when the clinic has no dentist or chair.
- On `POST /api/v1/appointments`, the API verifies both IDs are assigned to
  this clinic and active, uses SERIALIZABLE PostgreSQL transactions, and checks
  overlapping appointments for the **patient, dentist, and chair**. A cancelled
  appointment does not block a subsequent booking.
- Existing `OperationId` replay safeguards now include provider/chair IDs;
  attempts to reuse an existing operation ID with another resource get 409.

### Endpoints

| Verb | Route | Authorization |
| --- | --- | --- |
| GET | `/api/v1/scheduling/resources` | `booking` |
| POST | `/api/v1/scheduling/chairs` | `owner` |
| GET | `/api/v1/appointments` | `booking` |
| POST | `/api/v1/appointments` | `booking` |

Booking request additions (optional during prototype migration):
`dentistId: UUID|null`, `chairId: UUID|null`.

Error payloads include `invalid_dentist_resource`,
`invalid_chair_resource`, `patient_appointment_overlap`,
`dentist_appointment_overlap`, `chair_appointment_overlap`,
`operation_payload_mismatch` and `concurrent_booking_retry`.

## Synthetic automated regression

`scripts/smoke_api.py` now checks: chair provisioning and duplicate names,
clinic-isolated dentist/chair metadata, invalid cross-clinic resource assignment,
same-patient and cross-patient conflict cases, resource ID replay mismatch,
adjacent slots, cancellation release, and two concurrent users trying to reserve
the same chair. Backend and Flutter builds run on GitHub Actions.

## Critical remaining limitations

This is an **experimental feature for synthetic patients only**.

- The API still accepts `dentistId=null` or `chairId=null` for existing
  clients. Such bookings cannot prevent a dentist/chair collision. Require both
  after a safe migration and clinical workflow review.
- Existing databases cannot be upgraded by `EnsureCreated`. New
  `DentalChairs` table and appointment columns require tested EF Core
  production migrations and restore/rollback plans before any real deployment.
- Current provider selection is single-dentist; no shared provider team,
  recurring appointments, leave calendars, time-zone-aware staff working hours,
  chair-maintenance blocks, or guaranteed availability offline.
- A PostgreSQL serialization conflict (including one wrapped by EF Core's execution strategy) yields HTTP 409; clients must retry
  with the same operation UUID. Offline queues and conflict handling are not
  implemented.
- This prototype lacks independently reviewed security, HIPAA/Mauritanian
  privacy compliance, production-grade encryption/backup, and medical
  acceptance. Do not store real patient data or deploy publicly.

All work is in a review-only branch; no merge to `main` without owner approval.
