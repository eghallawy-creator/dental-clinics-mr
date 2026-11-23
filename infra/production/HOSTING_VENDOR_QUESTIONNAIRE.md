# Hosting-provider due-diligence questionnaire

Use this questionnaire with SDIN / the Nouakchott Data Hub or any alternative hosting provider. Do not share patient data, credentials, production connection strings or private keys during procurement.

## 1. Service and facility

- [ ] Is the offer public cloud, private cloud/VM, dedicated server, rack colocation or managed hosting?
- [ ] What is the exact physical data-centre address and which entity operates it?
- [ ] Is the facility's Tier III certification current? Please provide the Uptime Institute certificate/scope and expiry, not only a marketing statement.
- [ ] What are the power, UPS/generator, cooling, fire suppression, physical-access and network redundancy arrangements?
- [ ] Is 24/7 operations support available? What are the support hours, escalation path and response targets?

## 2. Compute, database and network

- [ ] What VM/server profiles, CPU/RAM limits, storage IOPS/throughput and scaling options are available?
- [ ] Can the customer control the Linux OS, firewall, private networking, snapshots and container runtime?
- [ ] Are static public IPs, private subnets, VLAN/VPN, DDoS protection and reverse DNS available?
- [ ] Can PostgreSQL 17 run on a dedicated encrypted volume with no public database port?
- [ ] Can the API, PostgreSQL, SeaweedFS, ClamAV, OpenBao and monitoring be isolated into separate private networks?
- [ ] What are bandwidth, monthly transfer, latency, packet-loss and traffic-overage terms?

## 3. Data location, privacy and subprocessors

- [ ] Confirm the country and exact region for primary data, replicas, snapshots, backups, logs, telemetry and support tooling.
- [ ] Identify every subprocessor and any remote support team that can access the host or storage.
- [ ] Can all primary and backup data remain in Mauritania?
- [ ] If any service or support access is outside Mauritania, identify the country and the applicable APD authorization/transfer process.
- [ ] Will the provider sign a written processor/confidentiality/security agreement and act only on documented customer instructions?
- [ ] Can the contract include Law 2017-020 obligations, transfer clauses where relevant, data export/return at contract termination, and permanent deletion after return?
- [ ] What audit evidence, access logs, physical-access records and independent security certifications can be supplied?

## 4. Encryption and key custody

- [ ] Is host/block storage encrypted at rest? Which algorithm and who controls the keys?
- [ ] Can the customer retain exclusive control of database, object-store and backup encryption keys?
- [ ] Is a KMS/HSM available, or can the customer operate OpenBao and provide the keys?
- [ ] Can provider personnel access plaintext data or customer keys during routine operations or support?
- [ ] Can key rotation and key revocation be tested without losing access to existing backups?

## 5. Backup, disaster recovery and exit

- [ ] Are backups stored in a separate failure domain and, preferably, a separate account?
- [ ] Can the customer bring pgBackRest and Restic repositories, enable object versioning/immutability and control retention?
- [ ] Where are disaster-recovery copies physically located?
- [ ] What contractual RPO/RTO is offered, and are restore tests included?
- [ ] Can the provider support a clean-host recovery exercise and provide evidence of restore duration?
- [ ] On contract termination, how are full database exports, object files, metadata, logs and encryption keys returned?
- [ ] How is permanent deletion certified after data return, including snapshots and replicas?

## 6. Service-level and commercial terms

- [ ] Monthly availability SLA and exclusions.
- [ ] Planned maintenance notice and emergency maintenance process.
- [ ] Incident notification and escalation targets.
- [ ] Support response/resolution targets by severity.
- [ ] Monthly and annual pricing, setup fees, bandwidth/storage overages, backup costs and exit/export costs.
- [ ] Contract term, renewal, cancellation and data-export lead time.

## 7. Required evidence before selection

Do not select a provider based only on a sales presentation. Obtain:
- [ ] Signed service description and SLA.
- [ ] Facility/certification evidence and data-location statement.
- [ ] Subprocessor list and support-access model.
- [ ] Security and encryption/key-management description.
- [ ] Backup/restore and DR procedure with measured RPO/RTO.
- [ ] Written processor/confidentiality clauses and data-return/deletion terms.
- [ ] APD/legal review of the hosting country and cloud arrangement.

**Selection rule:** prefer the provider that can prove data location, customer-controlled keys, least-privilege access, tested restoration, incident response and contractually enforceable data return/deletion—not simply the lowest monthly price.


## Local hosting candidate identified — SDIN Nouakchott Data Hub

The SDIN's current public infrastructure pages list the Nouakchott Data Hub as **in service** and offer a service-request path for hosting. SDIN describes it as a national Tier III-certified data centre inaugurated on 8 May 2025, with 100 server racks, sovereign in-country hosting, backup and business-continuity services. These are provider-published facility-level claims, not a negotiated Dental Clinics MR SLA or proof that a particular cloud/VM profile is currently available.

Before selecting SDIN, request written confirmation of:
- Availability of a dedicated VM/private-cloud service versus rack colocation, and whether the customer controls the Linux host and Docker network.
- Current Uptime Institute certificate, scope and expiry; the actual service SLA, maintenance exclusions and support response times.
- Exact location of PostgreSQL, SeaweedFS, OpenBao/KMS, backups, logs, telemetry and support access; whether all can remain in Mauritania.
- Customer-controlled encryption keys, off-site/independent backup options, immutable retention and a witnessed clean-host restore.
- Static IPs, private VLAN/VPN, DDoS protection, bandwidth, egress, incident notification, data export and certified deletion.
- Pricing, setup fees, minimum term, scaling, backup/DR charges and exit/export costs.

A local primary host does not automatically make the whole system domestic: foreign email/SMS, telemetry, remote support, object replicas or backup targets may still be international processing. Keep the APD 005/2025 and 004/2025 assessment for every such flow.

Public SDIN information and service request:
- Data Hub fact sheet: https://sdin-website.vercel.app/fr/projects/nouakchott-data-hub
- Hosting service request: https://sdin-website.vercel.app/fr/request?service=hosting
- SDIN contact: contact@sdin.mr, +222 45 25 22 15

The links above are for contacting the local infrastructure provider; they are not a Vercel hosting recommendation. Dental Clinics MR remains independent of Vercel.
