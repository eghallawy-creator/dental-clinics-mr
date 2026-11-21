# Storage capacity and cost study — dental-clinics-mr
Date: 2026-11-21. Illustrative USD public list prices, before tax and contractual discounts.

## Design target
200 clinics initially, five users each (1,000 user accounts). The platform can technically scale well above 2,000 GB (2 TB) of patient-document storage; this is NOT a free tier guarantee. Capacity is limited by budget, provider quotas, medical-data governance and operational reliability. Store structured clinical and finance data in PostgreSQL, and large x-ray/images/PDF files in dedicated private object storage with authenticated access, encryption, audit, backups and lifecycle rules. GitHub stores source code, never patient files.

## Baseline costs: 2,000 GB retained for all 12 months
- Cloudflare R2 Standard: 2,000 GB x $0.015 / GB-month = $30/month or $360/year, before API operations and taxes; R2 direct egress is typically zero-rated, subject to terms.
- Backblaze B2: 2 TB x $6.95 / TB-month = $13.90/month or $166.80/year, before all other expenses and subject to the provider's TB convention and transfer policy.
- Amazon S3 Standard (illustrative US East rate): 2,000 GB x $0.023 / GB-month = $46/month or $552/year, plus requests, Internet egress and other charges; regions vary.
Prices retrieved 2026-11-21 from official documentation. Verify region, account eligibility and updated terms before purchase.

## If storage grows by +2,000 GB each year
Year-end storage: 2 TB, 4 TB, 6 TB after years 1, 2 and 3.
If the uploads arrive gradually at a *uniform* rate, approximate average stored amounts are 1 TB, 3 TB and 5 TB over years 1, 2 and 3, respectively (not a guaranteed usage pattern).
R2 storage-only estimated year bills: $180, $540, $900 (using uniform growth). At a full 2TB for all twelve months, cost is $360. Price is based on GB-month, not annual GB uploaded.

## Additional expenses excluded
- PostgreSQL hosting and API compute, production availability/monitoring and optional edge gateway.
- Replicated or versioned data, backup copies, cross-region disaster recovery (2-3x logical storage may result depending on configuration), x-ray original + converted versions.
- Request fees, network transfer, support, secrets/KMS, encryption operations and incident response.
- Mauritanian clinical data privacy compliance. Before selecting any foreign cloud storage location, review Mauritania APD 2017-020 and its 2025/2026 cloud/transfer rules. No patient data should be uploaded while legal and security reviews are incomplete.

## Operational model
- Signed authenticated upload URLs with short expiry; object key must not include patient names.
- Enforce clinic identity on EVERY request before storage operations; never allow an unscoped bucket listing.
- Encrypt server-side (plus client-side encryption if justified), audit downloads, detect viruses, validate format/size.
- Store metadata as (clinic_id, patient_id, object_id, SHA-256, size, content_type, created_at, retention class, access policy).
- Use bucket quotas, monitoring, alerts at 70/85/95% capacity, restore drills, integrity checks and lifecycle rules.
- Avoid storing every 2TB on every phone; encrypted local caches should be scoped and size-limited.
- No provider is selected or provisioned in this commit; this file is for architecture and budgeting only.

## Official public references
- https://developers.cloudflare.com/r2/pricing/
- https://www.backblaze.com/cloud-storage/pricing
- https://aws.amazon.com/s3/pricing/
- https://www.apd.mr/
