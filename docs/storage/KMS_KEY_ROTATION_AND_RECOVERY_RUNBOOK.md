# Clinical object encryption — KMS rotation and recovery runbook

**Status:** operational design only. Not executed against AWS KMS or production data. Requires security review and a clinic-local offline key service before production approval.

## Key hierarchy

- One approved KMS/HSM-backed key-encryption key (KEK) per environment; production and non-production must never share keys.
- One random 256-bit data-encryption key (DEK) per clinical object.
- AES-256-GCM encrypts object bytes; KMS wraps the DEK. The database stores the wrapped DEK and key identifier, never a plaintext DEK.
- Encryption context must include immutable application, purpose, clinic UUID, and object UUID. Decryption must use the exact same context.
- Key policies must grant only the API workload's required GenerateDataKey/Decrypt operations and separately controlled administrative rotation/disable/delete operations. No wildcard principals or public access.

## Planned KEK rotation

1. Create a new KEK in the same approved key service and region. Do not disable or schedule deletion of the old KEK.
2. Grant the application identity access to both old and new KEKs for a controlled transition.
3. New uploads use only the new KEK. Persist the exact returned key ID and wrapped DEK for each object.
4. Rewrap existing DEKs by decrypting each wrapped DEK under its original key and encrypting that DEK under the new KEK with the identical encryption context. Do not decrypt or rewrite clinical object bytes.
5. Use a compare-and-swap/version condition when updating each metadata row. Record old/new key IDs, object ID, clinic ID, operation ID and outcome in an audit event; never log DEKs or wrapped key material.
6. Verify every rewrapped DEK can decrypt the same object, and verify object ciphertext length/SHA-256 remains unchanged.
7. Produce a reconciliation report: total eligible objects, migrated, failed, skipped, and unresolved. Retry failures idempotently.
8. Keep the old KEK enabled and recoverable until all objects and all backups/snapshots are proven rewrapped or recoverable. Only then follow the organization's approved key retirement policy.

## Recovery and break-glass

- Store KEK recovery material only in the KMS/HSM provider's approved recovery mechanism, with split administrative responsibility and MFA. Never place master keys in Git, appsettings, environment files, database backups, or ordinary object-store backups.
- Back up database metadata, object data, and key-service recovery state as separate but coordinated recovery domains.
- Restore to an isolated second host/network. Restore the key-service recovery state first, then database metadata and objects.
- Confirm the restored service can unwrap representative DEKs from every historical key version and decrypt representative files from every supported media type.
- Compare restored plaintext SHA-256 with the immutable metadata digest. A mismatch blocks clinical availability.
- Document recovery time objective (RTO), recovery point objective (RPO), approvers, evidence, and custody logs before production.
- If a key is suspected compromised, suspend affected access, preserve audit evidence, rotate/re-wrap under incident command, and assess whether object re-encryption is required. Do not delete the compromised key until forensic and recovery requirements are satisfied.

## Offline-first requirement

AWS KMS requires network access and does not meet WAN-disconnected clinic operation by itself. Production must use an approved clinic-local KMS/HSM or another independently reviewed key custody system that is reachable on the clinic LAN without internet. The local key service must itself support authenticated LAN clients, least privilege, encrypted transport, secure boot/OS hardening, tamper-resistant key storage where feasible, independent backup/recovery, and audited administrative access. If it is unavailable, uploads and downloads fail closed; there is no plaintext fallback.

## Required acceptance evidence (not yet obtained)

- [ ] Rotation tested with synthetic files under old and new KEKs.
- [ ] Rewrap operation is idempotent and safe under concurrent metadata updates.
- [ ] Old-key reads remain possible during transition.
- [ ] Restore tested on a second physical/virtual host without WAN connectivity.
- [ ] Wrong clinic/object encryption context fails.
- [ ] KEK outage and local service outage fail closed.
- [ ] Recovery process witnessed by two authorized operators.
- [ ] No plaintext DEK or master key appears in logs, traces, crash reports, or backups.
- [ ] RTO/RPO and restore evidence reviewed and approved.

**Do not schedule old-key deletion or enable real patient uploads until every acceptance item has evidence and independent security approval.**