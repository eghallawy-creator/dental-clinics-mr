# Synthetic dental image lab — experimental, not clinical storage

## Basis and licensing

The supplied `apexo-source.zip` was inspected locally. Relevant concepts include
appointment/patient image galleries, optional X-ray workflows and server-side
backups. The source is a GPL-3.0 Flutter/PocketBase application; our product is
Flutter + ASP.NET Core + PostgreSQL. **No GPL source code, graphical assets,
credentials, bundled binaries or configuration files were copied.**
This is a new, independent implementation of a limited gallery laboratory.

## Implemented in Dental Clinics MR

- `SyntheticPatientImage` model: clinic, patient, author, operation UUID,
  caption, a SHA-256 hash, byte count and a small PNG blob.
- `GET /api/v1/demo/patients/{patientId}/images`: list metadata only,
  authorized medical users, 50 most recent per patient.
- `GET /api/v1/demo/patients/{patientId}/images/{imageId}`: retrieve an
  authenticated preview, `Cache-Control: no-store`, metadata-only read audit.
- `POST /api/v1/demo/patients/{patientId}/images`: owner/dentist only;
  idempotent retries by operation UUID, 409 on altered payload.
- Arabic Flutter gallery opened from the patient's medical card; only a button
  for generating and viewing a fixed 24×24 geometric test pattern.
  There is **no file picker** and no camera/X-ray import.
- Read/create events record metadata without image contents. Role policies and
  tenant constraints apply to all routes.
- Postgres-backed smoke tests cover accepted fixture, rejected corrupt/SVG
  payloads, readback, idempotency and changed captions, authenticated and
  cross-clinic reads/writes, accountant denial and audit metadata. A .NET unit
  test covers PNG validation and the fixed-image fingerprint.

## Technical safety gates

All three endpoints return 404 unless BOTH:

1. ASPNETCORE_ENVIRONMENT=Development
2. DENTAL_DEMO_SCHEMA=true

The server accepts exactly **one internally generated PNG fixture**, verified
by SHA-256 hash, with a fixed synthetic caption. Supplying any other binary,
even a valid patient PNG, is rejected. Base64 input is bounded, PNG headers and
dimensions are sanity-checked, and the decoded image cannot exceed 256 KiB.
This is **not a general image-upload feature**, and clinic data is not copied
to an unencrypted offline cache.

## What is still missing before real clinical images

- Production image/object storage with encryption at rest and per-device key
  handling, secure transport, file-size policies, anti-malware/media decoding,
  stripping EXIF/identifying metadata, retention/erasure policy, access-log
  archiving, clinic backups and restore drills.
- Native photo picker and camera authorization, reliable encrypted offline
  queues, upload retries across network loss, and orphan cleanup.
- Real radiograph support (DICOM metadata/pixel interpretation, PHI redaction,
  validated viewer and specialist clinical acceptance).
- Production EF Core migrations for the new table, rollback rehearsal,
  independent security testing and applicable Mauritanian privacy approvals.

`EnsureCreated` **cannot migrate an existing database**. This branch's
schema must not be applied to persistent/production records without migrations.

Never upload or store patient names, photos, radiographs or any real health
information in this demo. No merge to `main`, deployment or real-patient use
without explicit owner approval.
