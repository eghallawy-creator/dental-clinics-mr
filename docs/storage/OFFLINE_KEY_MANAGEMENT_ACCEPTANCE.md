# Offline clinical object encryption — acceptance gate

Status: architecture and test specification only. **Not implemented, not production-approved.**
Applies to the Dental Clinics MR offline-first clinical object store.

## Non-negotiable behavior

1. Preserve original image, DICOM, PDF, video and other allowed bytes exactly: encryption is not compression or transcoding. After authorized decryption, verify the restored bytes with SHA-256 against the original digest.
2. Never upload a plaintext clinical object to S3, SeaweedFS, logs, crash dumps or analytics.
3. Keep each clinic's keys isolated. Bind every wrapped data key and every AEAD ciphertext to clinic ID, object ID, algorithm version, and content digest.
4. Use a cryptographically random per-object data key and a unique AEAD nonce. Never silently reuse a nonce/key pair.
5. Keep master keys out of source control, databases, environment-variable plaintext fallbacks, and ordinary application backups. Use an independently protected local key service/HSM/OS key store after threat modeling.
6. Fail closed if the local key service is locked or unavailable. Do not disable encryption or store a plaintext copy to make uploads succeed.
7. Make the local key service work without internet access. LAN access must be authenticated, authorized and encrypted; do not expose it publicly.
8. Back up and restore the master-key hierarchy through a separate, access-controlled recovery process. Test recovery with a second machine before clinical use.
9. Maintain a durable, transactional object lifecycle: pending -> scanned -> encrypted -> verified -> available. Handle interrupted writes, idempotency, quarantine, and orphan cleanup without exposing incomplete objects.
10. Audit every key operation and download without recording clinical content or secret key material.

## Required integration tests (not yet executed)

| ID | Test | Required result |
|---|---|---|
| OFF-01 | Disconnect WAN; create, encrypt, store and retrieve a synthetic file | Byte-for-byte restoration; identical SHA-256 |
| OFF-02 | Wrong clinic or object ID during decryption | Authentication failure; no plaintext returned |
| OFF-03 | Modify one ciphertext byte, nonce, tag or wrapped key | Authentication failure |
| OFF-04 | Kill API during each upload stage | No unverified object marked available |
| OFF-05 | Stop local key service | No plaintext fallback; safe failure |
| OFF-06 | Rotate master key; read objects encrypted under old and new keys | All authorized objects readable |
| OFF-07 | Restore keys, DB metadata and object store on a second host | Verified byte-identical recovery |
| OFF-08 | Test malware, unknown scanner verdict and scanner outage | Fail closed |
| OFF-09 | Test 1 MiB, 20 MiB, 1 GiB and large video | Bounded memory; chunked authenticated encryption and resumable transfer |
| OFF-10 | Test 100 million metadata entries with realistic file sizes and access patterns | Published storage, throughput, failure, cost and restore measurements |

## Scale is not capacity proof

A benchmark that counts 100,000,000 generated IDs without storing 100,000,000 independent byte payloads does **not** demonstrate capacity for 100,000,000 images/videos. Measure bytes physically stored, index size, replication overhead, p95/p99 latency, recovery time and disk failures. For illustration, 100 million objects averaging 5 MiB need about 477 TiB of raw object bytes **before** replication and backups.

## Current AWS KMS adapter limitations

The existing `AwsKmsEnvelopeEncryptionService` requires AWS network connectivity, processes at most 20 MiB per object, and does not satisfy OFF-01, OFF-07, OFF-09 or OFF-10. It is not a local KMS. Do not enable production clinical uploads until a separately reviewed offline key-management implementation and the acceptance tests above pass.
