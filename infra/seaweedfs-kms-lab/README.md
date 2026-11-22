# SeaweedFS + OpenBao SSE-KMS lab

> **Synthetic-only.** This lab uses OpenBao dev mode with an in-memory root key and temporary SeaweedFS storage. Never upload patient records or reuse these credentials in production.

## Why this lab exists

The medical API now supports MedicalStorage:EncryptionMode=SSE-KMS and verifies the returned encryption algorithm and KMS key ID on object writes and reads. SeaweedFS 4.54 includes an OpenBao/Vault Transit KMS provider. The provider uses Transit data-key encryption/decryption and reads key metadata from OpenBao.

This lab proves the complete S3-compatible request path:

1. SeaweedFS requests a data key from OpenBao Transit.
2. SeaweedFS stores the encrypted data key with the object.
3. HeadObject reports aws:kms and the configured key ID.
4. GetObject retrieves and decrypts the data key through OpenBao.
5. The returned bytes match the synthetic payload.

## Prerequisites

- Docker Engine and Docker Compose v2
- Python 3.10+
- Install boto3 with: python3 -m pip install boto3

## Run

From the repository root:

~~~bash
cd infra/seaweedfs-kms-lab
./bootstrap.sh
python3 smoke_kms.py
~~~

The lab binds OpenBao to 127.0.0.1:8200 and S3 to 127.0.0.1:8333. The generated s3-kms.json is mode 0600 and Git-ignored. The OpenBao token is scoped to one Transit key and only has read on key metadata plus update on that key's encrypt/decrypt endpoints. The S3 application identity is restricted to read/write on the single test bucket; a separate bootstrap identity creates the bucket.

Stop the lab with:

~~~bash
docker compose -f compose.yaml down
rm -f s3-kms.json
~~~

The dev-mode OpenBao key and SeaweedFS data are ephemeral. Recreating OpenBao without recreating SeaweedFS data would make prior test objects unreadable; this compose file uses temporary SeaweedFS storage to avoid that mismatch.

## Production configuration

Do not copy the dev-mode settings into production.

- Run OpenBao 2.7.3 or a later security-reviewed stable release in HA mode with persistent integrated Raft storage, TLS, a documented seal/recovery procedure, audit devices, restricted admin access, and independently protected snapshots.
- Enable Transit and create an AES-256-GCM key named dental-medical-files. Configure the SeaweedFS KMS provider in its S3 config JSON with type=openbao, an HTTPS address, transit_path=transit, and a CA certificate. Do not set tls_skip_verify=true.
- Use a dedicated AppRole/service identity and the least-privilege policy in openbao-policy.hcl. It requires read on transit/keys/dental-medical-files because SeaweedFS 4.54 calls DescribeKey, and update on the matching encrypt/decrypt paths. Do not give the SeaweedFS identity root, sys, policy-write, key-create, or key-delete privileges.
- Use a separate S3 identity limited to Read:dental-medical-files and Write:dental-medical-files. Provision the bucket and lifecycle policy separately. The API must never receive SeaweedFS admin or OpenBao credentials.
- Configure the API with MedicalStorage__EncryptionMode=SSE-KMS and MedicalStorage__KmsKeyId=dental-medical-files. The application fails closed if the returned algorithm or key ID differs.
- SeaweedFS 4.54's OpenBao provider obtains its token at provider initialization; it does not implement an in-process token-renewal loop. Therefore, do not issue a short-lived token and assume it will renew. Use a controlled credential lifetime, alert on token expiry, and schedule a rolling S3-service restart with newly issued credentials before expiry. A future SeaweedFS upgrade should be reviewed for token renewal support before removing this operational control.
- Rotate the Transit key using OpenBao's Transit rotation endpoint. Keep prior key versions decryptable; never lower the minimum decryption version or delete old versions until every stored object has been re-encrypted or retention-expired and a restore drill proves recovery.
- Back up OpenBao Raft snapshots and SeaweedFS object data independently, encrypt the snapshots, and keep recovery material outside the storage failure domain. Restore OpenBao first, then SeaweedFS, then PostgreSQL metadata; verify a pre-rotation object and a post-rotation object can both be read.
- Tus staging is separate from S3 encryption. Mount MedicalStorage__TusStagingPath on an encrypted persistent volume (LUKS, BitLocker, or cloud block-volume encryption), restrict filesystem access to the API service account, and set MedicalStorage__TusStagingVolumeEncrypted=true only after operator verification. The flag is an operator attestation, not automatic cryptographic measurement.

## Current limits

- This is a single-node synthetic integration lab, not an HA or recovery certification.
- The lab uses a root token only to bootstrap an ephemeral OpenBao dev server; the SeaweedFS runtime uses a key-scoped token.
- The production AppRole/token lifecycle and rolling-restart automation still require operational validation.
- KMS snapshot restore, key rotation, SeaweedFS cluster failover, and PostgreSQL/object consistency restore remain release gates.
