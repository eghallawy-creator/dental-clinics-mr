# Scheduling safety — synthetic prototype

The server now rejects overlapping appointments for the SAME patient in the SAME clinic, including simultaneous creation from different devices, using a PostgreSQL SERIALIZABLE transaction. The OperationId is retained for network retries; submitting the same ID with different fields yields HTTP 409. Adjacent times are allowed.

The Arabic Flutter screen displays appointments and allows clinic staff with booking permission to cancel a scheduled appointment, with confirmation. Cancellation records status, timestamp, version and audit action. A cancelled period can be rebooked.

## Actual endpoints

- GET /api/v1/appointments — status/version included, scoped to the authenticated clinic.
- POST /api/v1/appointments — checks patient overlap, returns 409 patient_appointment_overlap, operation_payload_mismatch or concurrent_booking_retry as appropriate.
- POST /api/v1/appointments/{id}/cancel — scoped to clinic, idempotent, keeps history; never deletes a medical record.

## Tests

scripts/smoke_api.py exercises overlapping appointments, an adjacent interval, simultaneous double booking, cancellation, repeat cancellation and cross-clinic cancellation denial. These tests use only synthetic patients in ephemeral CI PostgreSQL.

## Limitations / release blockers

- Conflict checking is patient-based only, NOT yet per dentist, dental chair or treatment room.
- Existing persistent databases cannot be upgraded using EnsureCreated; production EF migrations and rollback drills remain required.
- Manual staff booking is connected-only. There is no conflict resolution for genuinely offline device queues yet.
- No real patient data. No public launch without penetration testing, encryption, clinical workflow review and legal clearances.
