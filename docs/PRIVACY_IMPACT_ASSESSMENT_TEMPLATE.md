# Privacy and health-data impact assessment — working template

**Status: template for review by Mauritanian counsel, the clinic data controller and the APD. Not legal advice and not an authorization to process patient data.** Complete one assessment for the actual controller/processor arrangement, hosting region, subprocessors and data flows.

## 1. Processing overview

- Assessment owner:
- Clinic / controller(s):
- Platform provider / processor:
- Clinical and operational contacts:
- Date, version and review date:
- Intended go-live date:
- Hosting provider, physical country/region and legal entity:
- Primary database, object store, key manager, backups, logs, telemetry and support locations:
- APD filing/reference/receipt or written legal determination:
- Related contracts and security assessments:

Describe the service, the care workflows, the intended users and why each processing activity is necessary. Separate clinical care from billing, appointment reminders, analytics, support and product improvement; do not reuse clinical records for unrelated purposes.

## 2. Data inventory and classification

For each field or file category, document its source, purpose, necessity, users, recipients, retention, location and protection:

- Identity/contact and patient registration data.
- Health data: medical/dental history, diagnoses, odontograms, treatment plans, clinical notes, prescriptions, radiographs, photographs and attachments.
- Appointment and communication metadata.
- Billing, payment and debt records.
- Staff identity, professional role, access and audit records.
- Device identity, synchronization metadata and security events.
- Backups, exports, support bundles, logs, traces and monitoring data.

Mark direct identifiers, sensitive health data, credentials, encryption keys and pseudonymous data separately. Pseudonymized data may remain personal data. Do not include real patient examples in this assessment or in GitHub issues.

## 3. Mauritanian legal review points

The APD-published Law No. 2017-020 is the starting point for legal review. The following are issue-spotting references; counsel/APD must determine the current interpretation, implementing rules, exemptions and required formalities for the actual processing:

- Article 2 defines health data and relevant controller/processor concepts.
- Article 15 sets out conditions under which processing for health purposes is legitimate. The clinic must document the applicable basis for each purpose; do not assume that one general consent covers every secondary use.
- Article 16 addresses collection of health data from the data subject and conditions for collection from other sources.
- Articles 20–25 address transfers to third countries, adequacy and APD procedures/authorization. Assess not only the primary server but also replicas, backup storage, object storage, KMS, telemetry, remote support and incident tooling.
- Articles 32–44 address prior formalities, declarations/authorizations and changes to declared processing. Obtain a written determination of the applicable route; do not assume a consent form automatically removes all filing or transfer requirements.
- Article 46 addresses confidentiality and written commitments for persons processing data under the controller's authority.
- Articles 53–56 address data-subject access rights, including the specific patient-access provisions in Article 56.

The repository references APD Deliberations 004/2025 and 005/2025 as amended. Obtain the current official Arabic/French texts directly from APD and have counsel confirm their scope, effective status, country list, foreign-cloud conditions and application to this architecture before selecting a provider. Do not rely on a summary in a technical document as a legal determination.

Official starting points:
- Law No. 2017-020 (APD copy): https://www.apd.mr/fr/wp-content/uploads/2023/10/Loi-2017-020-sur-la-protection-des-donnees-a-caractere-personnel.pdf
- APD prior formalities: https://www.apd.mr/fr/formalites-prealables/
- APD compliance guide: https://www.apd.mr/fr/wp-content/uploads/2024/04/Guide-de-conformite-Fr.pdf

## 4. Roles, instructions and contracts

For each clinic, document whether it is the controller, joint controller or another legally appropriate role. Document the platform provider's processor role and every subprocessor. Confirm that the contract covers:

- Processing only on documented instructions and only for defined purposes.
- Confidentiality commitments and role-based access.
- Security controls, incident escalation and cooperation with APD/data-subject requests.
- Subprocessor approval, location and onward-transfer restrictions.
- Retention, export/return and verified deletion at contract termination, including replicas and backups.
- Audit evidence, vulnerability handling, business continuity and disaster recovery.
- Prohibition on advertising, sale, unrelated analytics or model training using patient records.

## 5. Data-flow and international-transfer assessment

Draw the complete flow from clinic device to API, PostgreSQL, SeaweedFS, OpenBao/KMS, backups, observability, support and disaster recovery. For every hop record encryption in transit, authentication, authorization, country, operator and retention.

| Flow / provider | Data categories | Country | Subprocessor/access | Transfer basis / APD status | Evidence |
|---|---|---|---|---|---|
| Primary host |  |  |  |  |  |
| PostgreSQL backups/WAL |  |  |  |  |  |
| Medical object storage |  |  |  |  |  |
| KMS / secret manager |  |  |  |  |  |
| Logs / metrics / traces |  |  |  |  |  |
| Remote support / incident tooling |  |  |  |  |  |

No provider is approved until the exact data location, support access, subprocessor chain, key custody, return/deletion process and APD transfer/formality requirements are evidenced. DNS, email/SMS, crash reporting and mobile push services may also disclose metadata and must be assessed.

## 6. Necessity, transparency and rights

- Identify the purpose and legal basis for every category and workflow.
- Minimize required fields and prevent optional data from becoming mandatory without clinical justification.
- Prepare patient-facing information in the languages used by the clinic, describing controller identity, purposes, recipients, retention, rights and contact route.
- Record consent/notice version, who presented it, when it was accepted or refused, and any withdrawal or limitation. Separate clinical-care basis from optional communication, sharing or research purposes.
- Define a verified identity workflow for access, correction, opposition and deletion requests, subject to applicable clinical/legal retention duties.
- Confirm the patient-access process with the clinic and counsel, including Article 56 requirements.
- Define guardian/representative workflows for minors and patients unable to act for themselves.
- Do not expose patient data to other clinics through shared search, analytics, exports, support or platform administration.

## 7. Threats and controls

Assess at least:

- Stolen or shared staff credentials; missing MFA; excessive administrator privilege.
- Lost/stolen phone or laptop; offline cache extraction; revoked device reconnecting.
- Cross-clinic API, SQL, object-store, sync and backup access.
- Malicious insider, compromised provider/support account or CI secret exposure.
- Ransomware, destructive administrator, corrupted database, deleted objects or unavailable KMS.
- Interrupted upload, malware, wrong-patient attachment and orphaned objects.
- PHI in Caddy/API logs, traces, metrics, crash reports, email, screenshots or support bundles.
- Unapproved foreign transfer, provider change, subcontractor or remote access.
- Inaccurate clinical record, duplicate sync operation, concurrency conflict or failed restore.

For each risk record likelihood, impact, inherent level, mitigation, test evidence, residual level, owner and acceptance date. A checkbox without evidence is not a control.

## 8. Retention, deletion and incident response

Define approved retention periods for active records, audit records, attachments, temporary upload chunks, exports, backups, logs and telemetry. Include backup expiry, legal holds, key destruction and contract exit. Deletion from the live application must not be represented as immediate erasure from immutable backups; document the expiry schedule and access restrictions.

Document incident classification, containment, credential/device/key revocation, evidence preservation, restoration, communications, and the legal decision-maker responsible for APD and patient notification obligations. Validate the applicable deadlines and thresholds with counsel/APD.

## 9. Residual risk and sign-off

List unresolved risks and why processing cannot proceed until they are resolved. Any acceptance must name the accountable controller and specify compensating controls, expiry date and review trigger.

- [ ] Controller and processor roles confirmed.
- [ ] Data inventory and complete data-flow map approved.
- [ ] Legal basis and patient information approved.
- [ ] APD declaration/authorization/receipt or documented exemption determination obtained as applicable.
- [ ] Cross-border and foreign-cloud requirements resolved in writing.
- [ ] Provider contracts and subprocessors approved.
- [ ] Retention, access, correction, deletion and patient-rights workflows tested.
- [ ] Security assessment, tenant isolation and recovery evidence reviewed.
- [ ] Incident and breach-response process approved.
- [ ] Clinic owner, controller, counsel/privacy reviewer and technical owner signed.

**Decision:** [ ] NO-GO  [ ] GO for the explicitly scoped pilot only

Approval does not extend to another clinic, another country, a new subprocessor or a new processing purpose without reassessment.


## Verified APD cloud and cross-border requirements (official APD texts checked 2026-11-22)

The APD's currently published amended deliberations make an important distinction:

1. **Deliberation 005/2025 (amended; APD page dated 30 April 2026):** public and private controllers using cloud services abroad to process personal data must request prior APD authorization under the applicable prior-formality regime. If the hosting country is not on the country list in Deliberation 004/2025, the cloud request must also include the relevant request for authorization to transfer data abroad.
2. **Deliberation 004/2025 (amended; APD page dated 30 April 2026):** a transfer to a country outside the published adequate-protection list requires prior APD authorization. The list can be updated; verify the destination country against the current official version at the time of procurement.
3. **Foreign-cloud contract clauses:** the APD's amended 005/2025 requires contract terms covering compliance with Law 2017-020, a specific cross-border transfer clause, return of data at contract end, and permanent deletion by the provider after data has been returned.

Therefore, an adequate-country listing does **not** by itself remove the separate prior APD authorization requirement for using foreign cloud services. Assess backups, replicas, object storage, KMS, telemetry and remote support—not only the primary database region. Obtain counsel/APD confirmation for the exact controller, service and data flows before signing or enabling a foreign cloud.

Official APD publications:
- Amended 005/2025: https://www.apd.mr/%D8%A7%D9%84%D9%85%D8%AF%D8%A7%D9%88%D9%84%D8%A9-%D8%B1%D9%82%D9%85-005-2025-%D8%AA%D8%AA%D8%B9%D9%84%D9%91%D9%82-%D8%A8%D8%A7%D9%84%D8%B4%D8%B1%D9%88%D8%B7-%D8%A7%D9%84%D8%AF%D9%86%D9%8A%D8%A7-%D8%A7/
- Amended 004/2025: https://www.apd.mr/%D8%A7%D9%84%D9%85%D8%AF%D8%A7%D9%88%D9%84%D8%A9-%D8%B1%D9%82%D9%85-004-2025-%D8%AA%D8%AD%D8%AF%D8%AF-%D8%B4%D8%B1%D9%88%D8%B7-%D9%88%D9%82%D9%88%D8%A7%D8%B9%D8%AF-%D8%A5%D8%AC%D8%B1%D8%A7%D8%A1%D8%A7/
- APD decisions index: https://www.apd.mr/%D8%A7%D9%84%D9%82%D8%B1%D8%A7%D8%B1%D8%A7%D8%AA/
