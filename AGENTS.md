# Engineering constraints

Medical confidentiality first. Use synthetic demo data only.
Never commit passwords, tokens, patient names/diagnoses, radiographs or production data.
Every database query must enforce clinic_id, and every action its authorized role.
Use idempotency identifiers on retriable writes, concurrency checks and metadata-only audit.
Cross-clinic access must never be opened without explicit consent and an approved legal framework.
Flutter is ONLINE-ONLY in the current prototype: do not imply encrypted offline EHR exists.
Do not force push or merge main without explicit repository-owner approval.
Maintain Arabic and French roadmap, currency MRU and FDI tooth numbering.
