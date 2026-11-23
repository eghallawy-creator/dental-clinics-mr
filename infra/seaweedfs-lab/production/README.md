# Production reference templates — medical storage

These files are **templates only**. They contain no credentials and must not be used as-is.

- `openbao-policy.hcl`: SeaweedFS may read metadata for the one Transit key and call only its encrypt/decrypt endpoints.
- `s3-config.production.example.json`: the API's S3 identity is limited to Read/Write for the medical bucket; the OpenBao AppRole is a separate identity.

Before deployment:

1. Provision the bucket and its lifecycle/retention policy using a separate bootstrap identity.
2. Create the Transit key and apply the policy using an OpenBao administrator workflow.
3. Inject S3 credentials, AppRole role ID/secret ID and the trusted OpenBao CA from the production secret manager.
4. Use HTTPS for OpenBao and a private S3 endpoint. Never set `tls_skip_verify`.
5. Confirm the exact actions against the pinned SeaweedFS version and run PUT/HEAD/GET/DELETE tests.
6. Confirm AppRole token renewal/reload behavior. The SeaweedFS 4.54 provider obtains its token at initialization; do not assume it renews a short-lived token in process. Use an alert and a controlled rolling restart with refreshed credentials before expiry.
7. Back up OpenBao Raft snapshots/recovery material separately from SeaweedFS object data. Test restoring the Transit key before restoring encrypted objects. Do not enable Transit `allow_plaintext_backup` for production keys unless a separately approved operator recovery procedure explicitly requires it; the synthetic lab enables it only to test the API.
8. For multi-node filer backups, configure the same least-privilege KMS provider under `[kms]` in SeaweedFS `security.toml` (or its supported `WEED_KMS_*` environment variables). `weed filer.backup` does not load the S3 gateway's JSON config and decrypts SSE-KMS objects before writing to the backup sink; encrypt the destination independently and restrict its credentials.
8. Keep prior Transit key versions decryptable until every object encrypted under them is retired or rewrapped and a restore drill proves recovery.

The API must never receive SeaweedFS admin credentials or the OpenBao root token. Do not grant `Admin`, bucket creation, broad listing, policy-write or key-management capabilities to the API or SeaweedFS runtime identity.
