# PowerSync offline upload contract — implementation gate

**Status: design contract only. No clinical uploader is enabled by this document.**
**Data policy: synthetic fixtures only until all release gates pass.**

This document is the required contract for the next implementation phase on top
of PR #38. It intentionally does not enable `MutationUploader` or add a generic
CRUD endpoint. The current Flutter authenticator remains download-only.

## Verified SDK contract

The app pins `powersync: ^2.6.2`. The SDK exposes:

- `MutationUploader.upload(PowerSyncDatabase, Future<void> abortSignal)`.
- `PowerSyncDatabase.getNextCrudTransaction()`.
- `CrudTransaction.crud`, `transactionId`, and `complete()`.
- `CrudEntry` fields: `clientId`, `transactionId`, `op`, `table`,
  `id`, `opData`, optional `previousValues`, and `metadata`.

A single `CrudTransaction` must be the atomic upload unit. Do not use
`getCrudBatch()` for clinical commands if it can split one local transaction
across upload batches. Call `complete()` only after the server confirms that
the entire transaction has committed or has already been applied idempotently.
On any network error, validation error, authorization error, conflict, or
aborted request, leave the transaction uncompleted so it remains queued.

## Transport contract

Endpoint: `POST /api/v1/sync/mutations`

Authentication:
- Existing API access token in the HTTP Authorization header.
- Enrolled `device_id` is resolved from the authenticated user's registered
  device record; it is not accepted as trusted identity from request payload.
- Clinic and staff IDs are derived from the authenticated principal and active
  database records.
- Require active clinic, active staff, active device, and an explicit
  allowlisted role for every command.

Request body, version 1:

```json
{
  "protocolVersion": 1,
  "transactions": [
    {
      "clientTransactionId": 42,
      "operations": [
        {
          "clientOperationId": 1001,
          "operationId": "a6d6dfe0-37c5-4a52-b9cb-64b56a8c4f7b",
          "entity": "patient",
          "action": "create",
          "entityId": "7a2e8c6a-70ab-4cf7-87b1-5b72fd9a0b01",
          "expectedVersion": null,
          "payload": {
            "name": "FAKE PATIENT",
            "phone": "000000000"
          }
        }
      ]
    }
  ]
}
```

The above is a wire-format example only. The implementation must generate a
stable UUID `operationId` when the local command is first created and persist
it with the local row/metadata. Do not generate a new operation UUID on each
retry. PowerSync's local `clientId` and `transactionId` are queue cursors,
not durable business idempotency keys; they reset when the local database is
recreated and must never be the sole server idempotency key.

Response:
- HTTP 200 only when every operation in every included transaction has a
  durable result and the whole transaction is committed.
- Include one result per `operationId`: `applied`, `replayed`, or
  `conflict` with current server version and a non-sensitive reason code.
- If one operation fails validation/authorization, reject the entire
  transaction. Do not acknowledge partial success.
- Client calls `CrudTransaction.complete()` only after HTTP 200 and verifies
  that the response contains exactly the submitted operation IDs and that all
  results are `applied` or `replayed`.
- A version conflict is a durable business outcome only if the server records
  the operation result and returns the full reconciliation data needed by the
  client. Otherwise leave the transaction pending and surface a blocking
  conflict state; never silently discard it.

## Initial command allowlist

The first implementation must support only:
1. `patient.create`
2. `patient.update` with `expectedVersion`
3. `appointment.create`
4. `appointment.cancel` with `expectedVersion`

Explicitly disallowed in phase 1:
- Visit notes, medical alerts, diagnosis, odontogram, treatment plan.
- Invoice, payment, refund, cash drawer, accounting.
- Lab orders and images/attachments.
- Generic SQL, arbitrary table names, arbitrary column patches, client-supplied
  clinic/staff/role/author IDs, hard deletes, and last-write-wins merges.

Patient and appointment handlers must reuse the existing validated .NET domain
rules and transaction semantics. Refactor them into application services before
calling them from both HTTP endpoints and the sync mutation endpoint; do not
copy/paste validation logic into a second implementation.

## Atomicity, idempotency and concurrency

- Persist a server-side operation ledger keyed by
  `(ClinicId, OperationId)`, with unique constraint and request-payload SHA-256.
- Bind each operation result to authenticated staff, registered device, entity,
  action, entity ID, payload hash, and creation time.
- Same operation ID + same canonical payload returns the original result.
- Same operation ID + different payload returns
  `409 operation_payload_mismatch`.
- A transaction is applied in one PostgreSQL transaction. The ledger rows,
  domain mutations, audit events and projection/outbox changes commit together.
- Validate patient, dentist, chair, appointment and all referenced resources
  inside the same clinic. Never trust foreign keys supplied by a device.
- Use optimistic concurrency on server entity versions. A stale update returns
  a typed conflict and never overwrites a newer version.
- Never retry a non-idempotent command with a new operation ID.
- Keep audit records free of clinical note text, bearer tokens and secrets.

## Local queue and user experience

- Only normal PowerSync tables with reviewed write permissions may enter the
  CRUD queue. Reference/download-only tables must be read-only in the app UI.
- The UI must display pending, syncing, failed, and conflict states per record.
- Do not show a successful cloud-save indicator until the server acknowledges
  the operation.
- Retain queued transactions on offline/network errors.
- Provide explicit conflict review and user-approved resolution; no automatic
  merge for clinical notes, diagnoses, alerts, financial data, or scheduling.
- Enforce a maximum operation count and serialized payload byte limit on both
  client and server. Reject oversized batches without acknowledging them.

## Required tests before enabling the uploader

1. SDK test: transaction contains multiple CRUD entries; one upload request
   preserves all entries and transaction boundaries.
2. A successful server commit is followed by exactly one
   `CrudTransaction.complete()`.
3. Timeout after server commit, followed by retry, returns `replayed` and
   does not apply the operation twice.
4. Duplicate operation ID with altered payload is rejected.
5. A stale entity version returns conflict and does not mutate the row.
6. One invalid operation rolls back all operations in its transaction.
7. Forged clinic, staff, author, role, device, entity ID, or table name cannot
   cross the server trust boundary.
8. Revoked device, disabled staff, and suspended clinic cannot upload.
9. Two clinics with colliding entity IDs remain isolated.
10. Offline queue survives app restart, OS process kill, and device reboot.
11. A lost response does not lose data; a lost encryption key does not silently
    recreate or overwrite the previous encrypted database.
12. Android, iOS and Windows release builds pass real-device integration tests.

## Database topology and RLS warning

PowerSync PostgreSQL logical replication is not a substitute for API-side RLS.
Do not assume a replication role's row visibility is constrained by ordinary
application RLS policies. Keep PowerSync on a dedicated, explicit projection
source with a publication/table allowlist, or another architecture reviewed
for the exact deployed PowerSync version. Do not point the PowerSync replication
credential at the full clinical OLTP database. Do not apply hand-written
projection triggers until the actual EF physical schema, ownership model,
replication privileges, deletion semantics and restore plan have been verified.

## Release decision

The uploader must remain disabled until:
- the command ledger migration and application services exist;
- the transaction endpoint and authorization tests pass;
- all acceptance tests above pass;
- the clinical role/field matrix is approved;
- encrypted cache recovery, device revocation and backup/restore are tested;
- a human reviewer approves the resulting pull request.

No production patient data may be used before independent security, privacy,
clinical and legal review.
