# SeaweedFS medical storage

The current architecture and runbook are maintained in [MEDICAL_FILES_PHASE_4.md](MEDICAL_FILES_PHASE_4.md).

## Current security baseline

- Production medical objects must use SSE-KMS with the configured OpenBao/Vault Transit key. SSE-S3 is retained only as a development compatibility mode; production startup rejects it.
- SeaweedFS receives a dedicated S3 identity and a narrowly scoped OpenBao AppRole. The OpenBao root token must never be supplied to the SeaweedFS process.
- tus uploads stage on a persistent encrypted volume outside wwwroot, then pass ClamAV and content-signature checks before streaming to SeaweedFS.
- Object keys are random; clinic, patient, uploader, operation ID, file type, size and SHA-256 metadata remain in PostgreSQL behind RLS.
- S3 and ClamAV lab ports are loopback-only. Production requires TLS/private network controls and secrets delivered through a secret manager.

## Synthetic lab

Use only synthetic data:

~~~bash
python3 infra/seaweedfs-lab/init.py --image chrislusf/seaweedfs:4.54
docker compose --env-file infra/seaweedfs-lab/.env -f infra/seaweedfs-lab/compose.yaml up -d seaweedfs clamav
~~~

The lab starts disposable OpenBao dev mode. It is not a production configuration and its in-memory Transit key is not a disaster-recovery solution. Run the KMS rotation and Restic restore acceptance tests described in MEDICAL_FILES_PHASE_4.md.

## Production configuration

At minimum, configure the following through the deployment secret manager:

- MedicalStorage__Enabled=true
- MedicalStorage__EncryptionMode=SSE-KMS
- MedicalStorage__KmsKeyId=<managed Transit key ID>
- MedicalStorage__TusStagingPath=<persistent encrypted staging mount>
- MedicalStorage__TusStagingVolumeEncrypted=true
- MedicalStorage__AccessKey and MedicalStorage__SecretKey=<dedicated S3 identity credentials>

The production endpoint must use HTTPS. The staging path must be outside the public web root and accessible only to the API service account. Verify BitLocker/LUKS/cloud-volume encryption and Windows ACLs/Linux permissions before setting the encryption attestation.

For coordinated backup and restore, recover OpenBao key versions first, then SeaweedFS object data and filer metadata, then PostgreSQL metadata from a matching recovery point. The API smoke test restores SeaweedFS while PostgreSQL remains online; it does not replace the full production OpenBao + SeaweedFS + pgBackRest disaster-recovery exercise.
