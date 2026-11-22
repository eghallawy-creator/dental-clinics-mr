#!/usr/bin/env python3
"""Direct PostgreSQL RLS smoke tests. Uses synthetic rows and psql only."""
import hashlib
import hmac
import os
import subprocess
import uuid


def run_psql(url, sql, expect_success=True):
    result = subprocess.run(
        ["psql", url, "-X", "-v", "ON_ERROR_STOP=1", "-A", "-t", "-c", sql],
        text=True, capture_output=True, check=False,
    )
    if expect_success and result.returncode != 0:
        raise AssertionError("psql failed:\n" + result.stdout + result.stderr)
    if not expect_success and result.returncode == 0:
        raise AssertionError("psql unexpectedly succeeded:\n" + result.stdout)
    return result.stdout.strip()


admin_url = os.environ["DENTAL_SUPERUSER_DATABASE_URL"]
app_url = os.environ["DENTAL_APP_DATABASE_URL"]
migrator_url = os.environ["DENTAL_MIGRATOR_DATABASE_URL"]
rls_key = bytes.fromhex(os.environ["DENTAL_RLS_HMAC_KEY"])


def rls_signature(clinic_id, actor_role):
    payload = f"{clinic_id}|{actor_role}".encode("utf-8")
    return hmac.new(rls_key, payload, hashlib.sha256).hexdigest()


a = run_psql(admin_url, """
SELECT \"ClinicId\"::text || '|' || \"Id\"::text
FROM public.\"Staff\"
WHERE \"EmailNormalized\" = 'CLINIC-A@EXAMPLE.INVALID'
""").split("|")
b = run_psql(admin_url, """
SELECT \"ClinicId\"::text || '|' || \"Id\"::text
FROM public.\"Staff\"
WHERE \"EmailNormalized\" = 'CLINIC-B@EXAMPLE.INVALID'
""").split("|")
clinic_a, staff_a = a
clinic_b, staff_b = b
assert clinic_a != clinic_b, "CI fixture clinics must be distinct"

role = run_psql(app_url, """
SELECT current_user || '|' ||
       r.rolsuper::text || '|' || r.rolbypassrls::text || '|' ||
       r.rolcreatedb::text || '|' || r.rolcreaterole::text || '|' ||
       r.rolreplication::text || '|' || r.rolcanlogin::text || '|' ||
       r.rolinherit::text || '|' ||
       has_schema_privilege(current_user, 'public', 'CREATE')::text || '|' ||
       has_database_privilege(current_user, current_database(), 'CREATE')::text || '|' ||
       EXISTS (
           SELECT 1
           FROM pg_roles candidate
           WHERE candidate.rolname <> current_user
             AND pg_has_role(current_user, candidate.oid, 'MEMBER')
       )::text || '|' ||
       pg_has_role(
           current_user,
           (SELECT datdba FROM pg_database WHERE datname = current_database()),
           'MEMBER')::text
FROM pg_roles r WHERE r.rolname = current_user
""")
assert role == "dental_app|false|false|false|false|false|true|false|false|false|false|false", role
print("PASS: API role has no elevated attributes, database/schema CREATE, ownership or role memberships")

migrator_role = run_psql(admin_url, """
SELECT r.rolsuper::text || '|' || r.rolbypassrls::text || '|' ||
       r.rolcreatedb::text || '|' || r.rolcreaterole::text || '|' ||
       r.rolreplication::text || '|' || r.rolcanlogin::text || '|' ||
       r.rolinherit::text || '|' ||
       has_database_privilege('dental_migrator', current_database(), 'CREATE')::text || '|' ||
       pg_has_role('dental_migrator', 'dental_auth_definer', 'SET')::text || '|' ||
       pg_has_role('dental_migrator', 'dental_auth_definer', 'USAGE')::text || '|' ||
       pg_has_role(
           'dental_migrator',
           (SELECT datdba FROM pg_database WHERE datname = current_database()),
           'MEMBER')::text || '|' ||
       EXISTS (
           SELECT 1 FROM pg_roles candidate
           WHERE candidate.rolname NOT IN ('dental_migrator', 'dental_auth_definer')
             AND pg_has_role('dental_migrator', candidate.oid, 'MEMBER')
       )::text
FROM pg_roles r WHERE r.rolname = 'dental_migrator'
""")
assert migrator_role == "false|false|false|false|false|true|false|false|true|false|false|false", migrator_role

definer_role = run_psql(admin_url, """
SELECT r.rolcanlogin::text || '|' || r.rolsuper::text || '|' ||
       r.rolcreatedb::text || '|' || r.rolcreaterole::text || '|' ||
       r.rolreplication::text || '|' || r.rolbypassrls::text || '|' ||
       r.rolinherit::text || '|' ||
       has_schema_privilege('dental_auth_definer', 'public', 'CREATE')::text || '|' ||
       has_database_privilege('dental_auth_definer', current_database(), 'CREATE')::text || '|' ||
       EXISTS (
           SELECT 1 FROM pg_roles candidate
           WHERE candidate.rolname <> 'dental_auth_definer'
             AND pg_has_role('dental_auth_definer', candidate.oid, 'MEMBER')
       )::text || '|' ||
       EXISTS (
           SELECT 1 FROM pg_roles member_role
           WHERE member_role.rolname NOT IN ('dental_auth_definer', 'dental_migrator')
             AND pg_has_role(member_role.oid, 'dental_auth_definer', 'MEMBER')
       )::text
FROM pg_roles r WHERE r.rolname = 'dental_auth_definer'
""")
assert definer_role == "false|false|false|false|false|true|false|false|false|false|false", definer_role
print("PASS: migrator has SET-only definer membership and the definer role is isolated")

protected_policy_shape = run_psql(admin_url, """
SELECT count(*)
FROM (
    SELECT expected.name,
           count(p.oid) AS total_policies,
           count(p.oid) FILTER (
               WHERE p.polcmd = '*'
                 AND p.polpermissive
                 AND cardinality(p.polroles) = 2
                 AND 'dental_app'::regrole::oid = ANY (p.polroles)
                 AND 'dental_migrator'::regrole::oid = ANY (p.polroles)
           ) AS app_migrator_permissive,
           count(p.oid) FILTER (
               WHERE p.polcmd = '*'
                 AND NOT p.polpermissive
                 AND cardinality(p.polroles) = 1
                 AND 0::oid = ANY (p.polroles)
           ) AS public_restrictive
    FROM unnest(ARRAY['Clinics', 'PlatformAdmins', 'PlatformAuditEvents', 'SubscriptionPlans', 'ClinicSubscriptions', 'Staff', 'Patients', 'Visits', 'DentalChairs', 'Appointments', 'Invoices', 'Payments', 'Audit', 'MedicalAlerts', 'ToothFindings', 'TreatmentPlanItems', 'LabCases', 'SyntheticPatientImages', 'TrustedDevices', 'SyncOperationReceipts', 'MedicationRequests', 'FiscalPeriods', 'LedgerAccounts', 'JournalEntries', 'JournalLines']::text[]) AS expected(name)
    LEFT JOIN pg_class c
      ON c.relname = expected.name
     AND c.relnamespace = 'public'::regnamespace
    LEFT JOIN pg_policy p ON p.polrelid = c.oid
    GROUP BY expected.name
) AS policy_shape
WHERE total_policies <> 2
   OR app_migrator_permissive <> 1
   OR public_restrictive <> 1
""")
assert protected_policy_shape == "0", protected_policy_shape
print("PASS: protected tables grant permissive RLS only to dental_app/dental_migrator and retain the PUBLIC restrictive floor")

rls_flags = run_psql(admin_url, """
SELECT count(*)
FROM unnest(ARRAY[
    'Clinics', 'PlatformAdmins', 'PlatformAuditEvents', 'SubscriptionPlans',
    'ClinicSubscriptions', 'Staff', 'Patients', 'Visits', 'DentalChairs',
    'Appointments', 'Invoices', 'Payments', 'Audit', 'MedicalAlerts',
    'ToothFindings', 'TreatmentPlanItems', 'LabCases', 'SyntheticPatientImages',
    'TrustedDevices', 'SyncOperationReceipts', 'MedicationRequests', 'FiscalPeriods', 'LedgerAccounts', 'JournalEntries', 'JournalLines'
]::text[]) AS expected(name)
LEFT JOIN pg_class c
  ON c.relname = expected.name
 AND c.relnamespace = 'public'::regnamespace
WHERE c.oid IS NULL OR NOT c.relrowsecurity OR NOT c.relforcerowsecurity
""")
assert rls_flags == "0", rls_flags
print("PASS: all 25 protected relations have ENABLE and FORCE ROW LEVEL SECURITY")

dangerous_privileges = run_psql(app_url, """
SELECT count(*)
FROM unnest(ARRAY[
    'Clinics', 'PlatformAdmins', 'PlatformAuditEvents', 'SubscriptionPlans',
    'ClinicSubscriptions', 'Staff', 'Patients', 'Visits', 'DentalChairs',
    'Appointments', 'Invoices', 'Payments', 'Audit', 'MedicalAlerts',
    'ToothFindings', 'TreatmentPlanItems', 'LabCases', 'SyntheticPatientImages',
    'TrustedDevices', 'SyncOperationReceipts', 'MedicationRequests', 'FiscalPeriods', 'LedgerAccounts', 'JournalEntries', 'JournalLines'
]::text[]) AS protected(table_name)
WHERE has_table_privilege(
          current_user, format('public.%I', table_name), 'TRUNCATE')
   OR has_table_privilege(
          current_user, format('public.%I', table_name), 'REFERENCES')
   OR has_any_column_privilege(
          current_user, format('public.%I', table_name), 'REFERENCES')
   OR has_table_privilege(
          current_user, format('public.%I', table_name), 'TRIGGER')
   OR has_table_privilege(
          current_user, format('public.%I', table_name), 'MAINTAIN')
""")
assert dangerous_privileges == "0", dangerous_privileges
print("PASS: API role cannot TRUNCATE, add REFERENCES/TRIGGER or MAINTAIN protected tables")

subscription_foreign_keys = run_psql(admin_url, """
SELECT count(*)
FROM pg_constraint
WHERE conrelid = 'public."ClinicSubscriptions"'::regclass
  AND contype = 'f'
  AND convalidated
  AND (
      (conname = 'FK_ClinicSubscriptions_Clinics_ClinicId'
       AND confrelid = 'public."Clinics"'::regclass)
      OR
      (conname = 'FK_ClinicSubscriptions_SubscriptionPlans_PlanId'
       AND confrelid = 'public."SubscriptionPlans"'::regclass)
  )
""")
assert subscription_foreign_keys == "2", subscription_foreign_keys
print("PASS: subscription history has validated FKs to clinics and plans")

medication_foreign_keys = run_psql(admin_url, """
SELECT count(*)
FROM pg_constraint
WHERE conrelid = 'public."MedicationRequests"'::regclass
  AND contype = 'f'
  AND convalidated
  AND (
      (conname = 'FK_MedicationRequests_Clinics_ClinicId'
       AND confrelid = 'public."Clinics"'::regclass)
      OR
      (conname = 'FK_MedicationRequests_Patients_ClinicId_PatientId'
       AND confrelid = 'public."Patients"'::regclass)
      OR
      (conname = 'FK_MedicationRequests_Staff_ClinicId_PrescriberId'
       AND confrelid = 'public."Staff"'::regclass)
  )
""")
assert medication_foreign_keys == "3", medication_foreign_keys
print("PASS: prescriptions have validated same-clinic foreign keys to clinic, patient and prescriber")

medication_constraints = run_psql(admin_url, """
SELECT count(*)
FROM pg_constraint
WHERE conrelid = 'public."MedicationRequests"'::regclass
  AND contype = 'c'
  AND convalidated
  AND conname::text = ANY (ARRAY[
      'CK_MedicationRequests_ClinicId','CK_MedicationRequests_Intent',
      'CK_MedicationRequests_RequiredText','CK_MedicationRequests_Status',
      'CK_MedicationRequests_DurationDays','CK_MedicationRequests_Quantity',
      'CK_MedicationRequests_RefillsAllowed','CK_MedicationRequests_Priority',
      'CK_MedicationRequests_ValidUntil','CK_MedicationRequests_SignatureState',
      'CK_MedicationRequests_Version'
  ])
""")
assert medication_constraints == "11", medication_constraints
print("PASS: prescription integrity constraints are present and validated")

treatment_billing_constraints = run_psql(admin_url, """
SELECT count(*)
FROM pg_constraint
WHERE conrelid = 'public."TreatmentPlanItems"'::regclass
  AND convalidated
  AND (
      (conname = 'FK_TreatmentPlanItems_Invoices_ClinicId_InvoiceId' AND contype = 'f')
      OR
      (conname = 'CK_TreatmentPlanItems_BillingState' AND contype = 'c')
  )
""")
assert treatment_billing_constraints == "2", treatment_billing_constraints
print("PASS: treatment billing has a validated clinic-composite invoice FK and billing-state constraint")

finance_foreign_keys = run_psql(admin_url, """
SELECT count(*)
FROM pg_constraint
WHERE convalidated AND contype='f'
  AND (
      (conrelid='public."FiscalPeriods"'::regclass AND conname IN (
          'FK_FiscalPeriods_Clinics_ClinicId','FK_FiscalPeriods_Staff_ClinicId_ClosedBy'))
      OR
      (conrelid='public."LedgerAccounts"'::regclass AND conname IN (
          'FK_LedgerAccounts_Clinics_ClinicId','FK_LedgerAccounts_LedgerAccounts_ClinicId_ParentAccountId'))
      OR
      (conrelid='public."JournalEntries"'::regclass AND conname IN (
          'FK_JournalEntries_Clinics_ClinicId','FK_JournalEntries_FiscalPeriods_ClinicId_FiscalPeriodId',
          'FK_JournalEntries_Staff_ClinicId_CreatedBy','FK_JournalEntries_Staff_ClinicId_PostedBy',
          'FK_JournalEntries_JournalEntries_ClinicId_ReversalOfId'))
      OR
      (conrelid='public."JournalLines"'::regclass AND conname IN (
          'FK_JournalLines_Clinics_ClinicId','FK_JournalLines_JournalEntries_ClinicId_JournalEntryId',
          'FK_JournalLines_LedgerAccounts_ClinicId_AccountId'))
  )
""")
assert finance_foreign_keys == "12", finance_foreign_keys
print("PASS: PCM ledger relations have 12 validated same-clinic foreign keys")

finance_checks = run_psql(admin_url, """
SELECT count(*)
FROM pg_constraint
WHERE convalidated AND contype='c'
  AND (
      (conrelid='public."FiscalPeriods"'::regclass AND conname IN (
          'CK_FiscalPeriods_DateRange','CK_FiscalPeriods_Status','CK_FiscalPeriods_ClosedState','CK_FiscalPeriods_Version'))
      OR
      (conrelid='public."LedgerAccounts"'::regclass AND conname IN (
          'CK_LedgerAccounts_AccountClass','CK_LedgerAccounts_NormalBalance','CK_LedgerAccounts_Code',
          'CK_LedgerAccounts_Name','CK_LedgerAccounts_PcmVersion'))
      OR
      (conrelid='public."JournalEntries"'::regclass AND conname IN (
          'CK_JournalEntries_Status','CK_JournalEntries_PostedState','CK_JournalEntries_Description',
          'CK_JournalEntries_EntryNumber','CK_JournalEntries_Version'))
      OR
      (conrelid='public."JournalLines"'::regclass AND conname IN (
          'CK_JournalLines_LineNumber','CK_JournalLines_Amounts','CK_JournalLines_Description'))
  )
""")
assert finance_checks == "17", finance_checks
print("PASS: PCM ledger data-integrity constraints are validated")

finance_triggers = run_psql(admin_url, """
SELECT count(*)
FROM pg_trigger
WHERE NOT tgisinternal AND (
    (tgrelid='public."LedgerAccounts"'::regclass AND tgname='dental_guard_ledger_account')
    OR (tgrelid='public."JournalLines"'::regclass AND tgname='dental_guard_journal_line')
    OR (tgrelid='public."JournalEntries"'::regclass AND tgname='dental_guard_journal_entry_update')
    OR (tgrelid='public."FiscalPeriods"'::regclass AND tgname='dental_guard_fiscal_period_update')
)
""")
assert finance_triggers == "4", finance_triggers
print("PASS: database posting, reversal, immutability and period triggers are installed")

finance_privileges = run_psql(admin_url, """
SELECT has_table_privilege('dental_app','public."JournalLines"','SELECT')::text || '|' ||
       has_table_privilege('dental_app','public."JournalLines"','INSERT')::text || '|' ||
       has_table_privilege('dental_app','public."JournalLines"','UPDATE')::text || '|' ||
       has_any_column_privilege('dental_app','public."JournalLines"','UPDATE')::text || '|' ||
       has_table_privilege('dental_app','public."JournalLines"','DELETE')::text || '|' ||
       has_column_privilege('dental_app','public."JournalEntries"','Status','UPDATE')::text || '|' ||
       has_column_privilege('dental_app','public."JournalEntries"','AccountingDate','UPDATE')::text
""")
assert finance_privileges == "true|true|false|false|false|true|false", finance_privileges
print("PASS: journal lines are append-only and journal posting exposes only lifecycle columns")

medication_privileges = run_psql(admin_url, """
SELECT has_table_privilege('dental_app', 'public."MedicationRequests"', 'SELECT')::text || '|' ||
       has_table_privilege('dental_app', 'public."MedicationRequests"', 'INSERT')::text || '|' ||
       has_column_privilege('dental_app', 'public."MedicationRequests"', 'Status', 'UPDATE')::text || '|' ||
       has_column_privilege('dental_app', 'public."MedicationRequests"', 'StatusReason', 'UPDATE')::text || '|' ||
       has_column_privilege('dental_app', 'public."MedicationRequests"', 'SignedAt', 'UPDATE')::text || '|' ||
       has_column_privilege('dental_app', 'public."MedicationRequests"', 'Version', 'UPDATE')::text || '|' ||
       has_column_privilege('dental_app', 'public."MedicationRequests"', 'UpdatedAt', 'UPDATE')::text || '|' ||
       has_column_privilege('dental_app', 'public."MedicationRequests"', 'MedicationName', 'UPDATE')::text || '|' ||
       has_table_privilege('dental_app', 'public."MedicationRequests"', 'DELETE')::text || '|' ||
       has_table_privilege('dental_app', 'public."MedicationRequests"', 'TRUNCATE')::text
""")
assert medication_privileges == "true|true|true|true|true|true|true|false|false|false", medication_privileges
print("PASS: runtime role can read/create and update only prescription lifecycle fields; content, delete and truncate are denied")

assert run_psql(app_url, 'SELECT count(*) FROM public."Patients"') == "0"
assert run_psql(app_url, 'SELECT count(*) FROM public."MedicationRequests"') == "0"
assert run_psql(app_url, 'SELECT count(*) FROM public."Clinics"') == "0"
print("PASS: no tenant context fails closed on clinic-owned and directory rows")

patient_a = str(uuid.uuid4())
patient_b = str(uuid.uuid4())
operation_a = str(uuid.uuid4())
operation_b = str(uuid.uuid4())

def insert_patient(clinic, patient_id, operation_id, name):
    signature = rls_signature(clinic, "owner")
    run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{signature}', true);
INSERT INTO public."Patients"
    ("Id", "ClinicId", "OperationId", "Name", "Version", "UpdatedAt")
VALUES
    ('{patient_id}', '{clinic}', '{operation_id}', '{name}', 1, now());
COMMIT;
""")

insert_patient(clinic_a, patient_a, operation_a, "RLS-SYNTHETIC-A")
insert_patient(clinic_b, patient_b, operation_b, "RLS-SYNTHETIC-B")

signature_a = rls_signature(clinic_a, "owner")
visible = run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic_a}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{signature_a}', true);
SELECT (SELECT count(*) FROM public."Patients" WHERE "Id" = '{patient_a}')
       || '|' ||
       (SELECT count(*) FROM public."Patients" WHERE "Id" = '{patient_b}');
COMMIT;
SELECT count(*) FROM public."Patients";
""").splitlines()
assert "1|0" in visible, visible
assert visible[-1] == "0", visible
print("PASS: clinic A sees only A rows; SET LOCAL does not leak after COMMIT")

invalid_context = run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic_a}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{"0" * 64}', true);
SELECT count(*) FROM public."Patients";
COMMIT;
""").splitlines()
assert invalid_context[-2] == "0", invalid_context
print("PASS: changing tenant GUCs without the valid HMAC cannot reveal rows")

spoofed_id = str(uuid.uuid4())
run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic_a}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{signature_a}', true);
INSERT INTO public."Patients"
    ("Id", "ClinicId", "OperationId", "Name", "Version", "UpdatedAt")
VALUES
    ('{spoofed_id}', '{clinic_b}', '{uuid.uuid4()}', 'RLS-SPOOF-ATTEMPT', 1, now());
COMMIT;
""", expect_success=False)
print("PASS: WITH CHECK rejects a row stamped with another clinic ID")

visit_id = str(uuid.uuid4())
run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic_a}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{signature_a}', true);
INSERT INTO public."Visits"
    ("Id", "ClinicId", "PatientId", "DentistId", "ClinicalNote", "OccurredAt")
VALUES
    ('{visit_id}', '{clinic_a}', '{patient_b}', '{staff_a}',
     'SYNTHETIC CROSS-CLINIC FK TEST', now());
COMMIT;
""", expect_success=False)
print("PASS: composite foreign key blocks A linking a visit to B patient")

# Financial records must retain clinic-composite references even if a caller
# submits a known UUID belonging to a different clinic.
invoice_a = str(uuid.uuid4())
invoice_b = str(uuid.uuid4())
invoice_operation_a = str(uuid.uuid4())
invoice_operation_b = str(uuid.uuid4())

def insert_invoice(clinic, patient, invoice_id, operation_id):
    signature = rls_signature(clinic, "owner")
    run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{signature}', true);
INSERT INTO public."Invoices"
    ("Id","ClinicId","PatientId","OperationId","TotalMru","Description","CreatedAt")
VALUES
    ('{invoice_id}','{clinic}','{patient}','{operation_id}',100,'SYNTHETIC RLS INVOICE',now());
COMMIT;
""")

insert_invoice(clinic_a, patient_a, invoice_a, invoice_operation_a)
insert_invoice(clinic_b, patient_b, invoice_b, invoice_operation_b)

run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic_a}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{signature_a}', true);
INSERT INTO public."TreatmentPlanItems"
    ("Id","ClinicId","PatientId","AuthorId","OperationId","ToothFdi",
     "ProcedureName","FeeMru","Status","InvoiceId","BilledAt","Version",
     "CreatedAt","UpdatedAt")
VALUES
    ('{uuid.uuid4()}','{clinic_a}','{patient_a}','{staff_a}','{uuid.uuid4()}',36,
     'SYNTHETIC CROSS-CLINIC BILLING FK',10,'completed','{invoice_b}',now(),1,now(),now());
COMMIT;
""", expect_success=False)
print("PASS: clinic A cannot link its treatment item to clinic B invoice")

run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic_a}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{signature_a}', true);
INSERT INTO public."Payments"
    ("Id","ClinicId","InvoiceId","OperationId","AmountMru","Method","CreatedAt")
VALUES
    ('{uuid.uuid4()}','{clinic_a}','{invoice_b}','{uuid.uuid4()}',10,'cash',now());
COMMIT;
""", expect_success=False)
print("PASS: clinic A cannot post a payment against clinic B invoice")

# PCM ledger fixtures prove that periods, accounts, journals and lines remain
# clinic-scoped, and that journal line content is append-only to the API role.
period_a, period_b = str(uuid.uuid4()), str(uuid.uuid4())
account_a, account_b = str(uuid.uuid4()), str(uuid.uuid4())
entry_a = str(uuid.uuid4())

def insert_period(clinic, period_id, code):
    run_psql(admin_url, f"""
SELECT set_config('app.actor_role','owner',false);
INSERT INTO public."FiscalPeriods"
    ("Id","ClinicId","Code","StartsOn","EndsOn","Status","Version","CreatedAt","UpdatedAt")
VALUES
    ('{period_id}','{clinic}','{code}','2026-01-01','2026-12-31','open',1,now(),now());
""")

def insert_ledger_account(clinic, account_id, code):
    run_psql(admin_url, f"""
SELECT set_config('app.actor_role','owner',false);
INSERT INTO public."LedgerAccounts"
    ("Id","ClinicId","Code","Name","AccountClass","NormalBalance","PcmVersion",
     "IsPostable","Active","CreatedAt","UpdatedAt")
VALUES
    ('{account_id}','{clinic}','{code}','RLS synthetic account',5,'debit','PCM96',true,true,now(),now());
""")

insert_period(clinic_a, period_a, "RLS-2026-A")
insert_period(clinic_b, period_b, "RLS-2026-B")
insert_ledger_account(clinic_a, account_a, "RLS-CASH-A")
insert_ledger_account(clinic_b, account_b, "RLS-CASH-B")

run_psql(admin_url, f"""
SELECT set_config('app.actor_role','owner',false);
INSERT INTO public."JournalEntries"
    ("Id","ClinicId","FiscalPeriodId","OperationId","EntryNumber","AccountingDate",
     "Description","SourceType","CreatedBy")
VALUES
    ('{entry_a}','{clinic_a}','{period_a}','{uuid.uuid4()}','RLS-JRN-A',
     '2026-11-22','RLS synthetic draft','manual','{staff_a}');
""")

# Under clinic A context, clinic B master rows are invisible.
ledger_visibility = run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id','{clinic_a}',true);
SELECT set_config('app.actor_role','owner',true);
SELECT set_config('app.clinic_signature','{signature_a}',true);
SELECT (SELECT count(*) FROM public."FiscalPeriods" WHERE "Id"='{period_a}')
       || '|' ||
       (SELECT count(*) FROM public."FiscalPeriods" WHERE "Id"='{period_b}')
       || '|' ||
       (SELECT count(*) FROM public."LedgerAccounts" WHERE "Id"='{account_a}')
       || '|' ||
       (SELECT count(*) FROM public."LedgerAccounts" WHERE "Id"='{account_b}');
COMMIT;
""")
assert ledger_visibility == "1|0|1|0", ledger_visibility
print("PASS: clinic A cannot read clinic B fiscal periods or ledger accounts")

run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id','{clinic_a}',true);
SELECT set_config('app.actor_role','owner',true);
SELECT set_config('app.clinic_signature','{signature_a}',true);
INSERT INTO public."JournalEntries"
    ("Id","ClinicId","FiscalPeriodId","OperationId","EntryNumber","AccountingDate",
     "Description","SourceType","CreatedBy")
VALUES
    ('{uuid.uuid4()}','{clinic_a}','{period_b}','{uuid.uuid4()}','RLS-CROSS-PERIOD',
     '2026-11-22','Cross clinic period FK test','manual','{staff_a}');
COMMIT;
""", expect_success=False)
print("PASS: clinic A cannot create a journal entry against clinic B period")

run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id','{clinic_a}',true);
SELECT set_config('app.actor_role','owner',true);
SELECT set_config('app.clinic_signature','{signature_a}',true);
INSERT INTO public."JournalLines"
    ("Id","ClinicId","JournalEntryId","AccountId","LineNumber","Description","DebitMru","CreditMru")
VALUES
    ('{uuid.uuid4()}','{clinic_a}','{entry_a}','{account_b}',1,'Cross clinic account FK test',10,0);
COMMIT;
""", expect_success=False)
print("PASS: clinic A cannot attach a journal line to clinic B ledger account")

line_a = str(uuid.uuid4())
run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id','{clinic_a}',true);
SELECT set_config('app.actor_role','owner',true);
SELECT set_config('app.clinic_signature','{signature_a}',true);
INSERT INTO public."JournalLines"
    ("Id","ClinicId","JournalEntryId","AccountId","LineNumber","Description","DebitMru","CreditMru")
VALUES
    ('{line_a}','{clinic_a}','{entry_a}','{account_a}',1,'Append-only test line',10,0);
COMMIT;
""")
run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id','{clinic_a}',true);
SELECT set_config('app.actor_role','owner',true);
SELECT set_config('app.clinic_signature','{signature_a}',true);
UPDATE public."JournalLines" SET "DebitMru"=20 WHERE "Id"='{line_a}';
COMMIT;
""", expect_success=False)
run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id','{clinic_a}',true);
SELECT set_config('app.actor_role','owner',true);
SELECT set_config('app.clinic_signature','{signature_a}',true);
DELETE FROM public."JournalLines" WHERE "Id"='{line_a}';
COMMIT;
""", expect_success=False)
print("PASS: journal lines are append-only for the runtime role")

run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id','{clinic_a}',true);
SELECT set_config('app.actor_role','owner',true);
SELECT set_config('app.clinic_signature','{signature_a}',true);
UPDATE public."JournalEntries"
SET "Status"='posted',"PostedAt"=now(),"PostedBy"='{staff_a}',
    "Version"="Version"+1,"UpdatedAt"=now()
WHERE "Id"='{entry_a}';
COMMIT;
""", expect_success=False)
print("PASS: database trigger rejects an unbalanced journal posting")

run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id','{clinic_a}',true);
SELECT set_config('app.actor_role','owner',true);
SELECT set_config('app.clinic_signature','{signature_a}',true);
UPDATE public."FiscalPeriods"
SET "Status"='closed',"ClosedAt"=now(),"ClosedBy"='{staff_a}',
    "Version"="Version"+1,"UpdatedAt"=now()
WHERE "Id"='{period_a}';
COMMIT;
""", expect_success=False)
print("PASS: database trigger prevents closing a period with draft journal entries")

# Medication requests must be tenant-scoped and tied to a same-clinic patient and prescriber.
medication_a = str(uuid.uuid4())
medication_b = str(uuid.uuid4())
medication_operation_a = str(uuid.uuid4())
medication_operation_b = str(uuid.uuid4())

def insert_medication_request(clinic, patient, prescriber, row_id, operation_id):
    signature = rls_signature(clinic, "owner")
    run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{signature}', true);
INSERT INTO public."MedicationRequests"
    ("Id","ClinicId","PatientId","PrescriberId","OperationId",
     "MedicationName","Strength","Form","Dose","Route","Frequency",
     "DurationDays","Quantity","QuantityUnit","RefillsAllowed","Instructions",
     "Intent","Priority","SubstitutionAllowed","Status","AuthoredAt",
     "Version","CreatedAt","UpdatedAt")
VALUES
    ('{row_id}','{clinic}','{patient}','{prescriber}','{operation_id}',
     'SYNTHETIC MEDICATION','500 mg','capsule','1 capsule','oral','once daily',
     5,5,'capsule',0,'SYNTHETIC RLS FIXTURE',
     'order','routine',false,'draft',now(),1,now(),now());
COMMIT;
""")

insert_medication_request(clinic_a, patient_a, staff_a, medication_a, medication_operation_a)
insert_medication_request(clinic_b, patient_b, staff_b, medication_b, medication_operation_b)
medication_visibility = run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic_a}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{signature_a}', true);
SELECT (SELECT count(*) FROM public."MedicationRequests" WHERE "Id" = '{medication_a}')
       || '|' ||
       (SELECT count(*) FROM public."MedicationRequests" WHERE "Id" = '{medication_b}');
COMMIT;
SELECT count(*) FROM public."MedicationRequests";
""").splitlines()
assert "1|0" in medication_visibility, medication_visibility
assert medication_visibility[-1] == "0", medication_visibility
print("PASS: MedicationRequests is clinic-isolated and transaction-local RLS context does not leak")

run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic_a}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{signature_a}', true);
INSERT INTO public."MedicationRequests"
    ("Id","ClinicId","PatientId","PrescriberId","OperationId",
     "MedicationName","Strength","Form","Dose","Route","Frequency",
     "DurationDays","Quantity","QuantityUnit","RefillsAllowed","Instructions",
     "Intent","Priority","SubstitutionAllowed","Status","AuthoredAt",
     "Version","CreatedAt","UpdatedAt")
VALUES
    ('{uuid.uuid4()}','{clinic_a}','{patient_b}','{staff_a}','{uuid.uuid4()}',
     'SYNTHETIC CROSS-TENANT PATIENT','500 mg','capsule','1 capsule','oral','once daily',
     5,5,'capsule',0,'SYNTHETIC FK ATTEMPT',
     'order','routine',false,'draft',now(),1,now(),now());
COMMIT;
""", expect_success=False)
print("PASS: composite foreign key blocks a prescription linking to another clinic's patient")

run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic_a}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{signature_a}', true);
INSERT INTO public."MedicationRequests"
    ("Id","ClinicId","PatientId","PrescriberId","OperationId",
     "MedicationName","Strength","Form","Dose","Route","Frequency",
     "DurationDays","Quantity","QuantityUnit","RefillsAllowed","Instructions",
     "Intent","Priority","SubstitutionAllowed","Status","AuthoredAt",
     "Version","CreatedAt","UpdatedAt")
VALUES
    ('{uuid.uuid4()}','{clinic_b}','{patient_b}','{staff_b}','{uuid.uuid4()}',
     'SYNTHETIC SPOOFED CLINIC','500 mg','capsule','1 capsule','oral','once daily',
     5,5,'capsule',0,'SYNTHETIC RLS ATTEMPT',
     'order','routine',false,'draft',now(),1,now(),now());
COMMIT;
""", expect_success=False)
print("PASS: RLS WITH CHECK rejects a prescription stamped with another clinic ID")

# Trusted devices and append-only sync receipts are clinic-owned security records.
device_a = str(uuid.uuid4())
device_b = str(uuid.uuid4())
device_a_row = str(uuid.uuid4())
device_b_row = str(uuid.uuid4())
client_id = str(uuid.uuid4())
receipt_a = str(uuid.uuid4())
receipt_b = str(uuid.uuid4())
nonce_hex = "00" * 12
cipher_hex = "11" * 32
tag_hex = "22" * 16
payload_hash = "A" * 64

def insert_trusted_device(clinic, staff, row_id, device_id, name):
    signature = rls_signature(clinic, "owner")
    run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{signature}', true);
INSERT INTO public."TrustedDevices"
    ("Id", "ClinicId", "UserId", "DeviceId", "DeviceName", "SecretKeyVersion",
     "SecretNonce", "SecretCiphertext", "SecretTag", "Active", "Version",
     "LastLeaseIssuedAtUnixSeconds", "CreatedAt", "LastSeenAt", "RevokedAt")
VALUES
    ('{row_id}', '{clinic}', '{staff}', '{device_id}', '{name}', 'v1',
     decode('{nonce_hex}', 'hex'), decode('{cipher_hex}', 'hex'), decode('{tag_hex}', 'hex'),
     true, 1, 0, now(), now(), NULL);
COMMIT;
""")

insert_trusted_device(clinic_a, staff_a, device_a_row, device_a, "RLS SYNTHETIC DEVICE A")
insert_trusted_device(clinic_b, staff_b, device_b_row, device_b, "RLS SYNTHETIC DEVICE B")

def insert_sync_receipt(clinic, device_id, receipt_id, client_id, operation_id):
    signature = rls_signature(clinic, "owner")
    run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{signature}', true);
INSERT INTO public."SyncOperationReceipts"
    ("Id", "ClinicId", "DeviceId", "ClientId", "ClientOperationId", "PayloadSha256", "CreatedAt")
VALUES
    ('{receipt_id}', '{clinic}', '{device_id}', '{client_id}', {operation_id}, '{payload_hash}', now());
COMMIT;
""")

insert_sync_receipt(clinic_a, device_a, receipt_a, client_id, 1)
insert_sync_receipt(clinic_b, device_b, receipt_b, str(uuid.uuid4()), 1)
device_visibility = run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic_a}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{signature_a}', true);
SELECT (SELECT count(*) FROM public."TrustedDevices" WHERE "DeviceId" = '{device_a}')
       || '|' ||
       (SELECT count(*) FROM public."TrustedDevices" WHERE "DeviceId" = '{device_b}')
       || '|' ||
       (SELECT count(*) FROM public."SyncOperationReceipts" WHERE "Id" = '{receipt_a}')
       || '|' ||
       (SELECT count(*) FROM public."SyncOperationReceipts" WHERE "Id" = '{receipt_b}');
COMMIT;
""").splitlines()
assert device_visibility[-2] == "1|0|1|0", device_visibility
print("PASS: trusted devices and sync receipts are isolated across clinics")

run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic_a}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{signature_a}', true);
INSERT INTO public."TrustedDevices"
    ("Id", "ClinicId", "UserId", "DeviceId", "DeviceName", "SecretKeyVersion",
     "SecretNonce", "SecretCiphertext", "SecretTag", "Active", "Version",
     "LastLeaseIssuedAtUnixSeconds", "CreatedAt", "LastSeenAt", "RevokedAt")
VALUES
    ('{uuid.uuid4()}', '{clinic_b}', '{staff_b}', '{uuid.uuid4()}',
     'RLS DEVICE TENANT SPOOF', 'v1', decode('{nonce_hex}', 'hex'),
     decode('{cipher_hex}', 'hex'), decode('{tag_hex}', 'hex'),
     true, 1, 0, now(), now(), NULL);
COMMIT;
""", expect_success=False)
print("PASS: TrustedDevices WITH CHECK rejects a foreign clinic ID")

run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic_a}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{signature_a}', true);
INSERT INTO public."SyncOperationReceipts"
    ("Id", "ClinicId", "DeviceId", "ClientId", "ClientOperationId", "PayloadSha256", "CreatedAt")
VALUES
    ('{uuid.uuid4()}', '{clinic_a}', '{device_b}', '{uuid.uuid4()}', 2, '{payload_hash}', now());
COMMIT;
""", expect_success=False)
print("PASS: sync receipt cannot reference another clinic's device")

run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic_a}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{signature_a}', true);
UPDATE public."TrustedDevices" SET "Active" = false,
    "RevokedAt" = now(), "Version" = "Version" + 1
WHERE "DeviceId" = '{device_b}';
COMMIT;
""")
assert run_psql(admin_url, f'SELECT "Active"::text FROM public."TrustedDevices" WHERE "DeviceId" = \'{device_b}\'') == "true"
print("PASS: clinic A cannot revoke clinic B devices")

run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic_a}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{signature_a}', true);
UPDATE public."SyncOperationReceipts" SET "PayloadSha256" = '{"B" * 64}'
WHERE "Id" = '{receipt_a}';
COMMIT;
""", expect_success=False)
print("PASS: sync receipts are append-only for the API role")

# Audit history and sync receipts must not be mutable or truncatable by the API.
for table in ("Audit", "PlatformAuditEvents", "SyncOperationReceipts", "JournalLines"):
    run_psql(
        app_url,
        f'UPDATE public."{table}" SET "Id" = "Id" WHERE false',
        expect_success=False,
    )
    run_psql(
        app_url,
        f'DELETE FROM public."{table}" WHERE false',
        expect_success=False,
    )
    run_psql(
        app_url,
        f'TRUNCATE TABLE public."{table}"',
        expect_success=False,
    )
print("PASS: audit, sync evidence and journal lines reject UPDATE, DELETE and TRUNCATE")

assert run_psql(migrator_url, 'SELECT count(*) FROM public."Patients"') == "0"
print("PASS: FORCE ROW LEVEL SECURITY also applies to the table owner without tenant context")

run_psql(app_url, """
ALTER TABLE public."Patients" DISABLE ROW LEVEL SECURITY
""", expect_success=False)
print("PASS: API role cannot disable RLS")

platform_tenant_id = "00000000-0000-0000-0000-000000000000"
owner_platform_signature = rls_signature(platform_tenant_id, "owner")
platform_signature = rls_signature(platform_tenant_id, "platform_admin")
clinic_role = run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{platform_tenant_id}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{owner_platform_signature}', true);
SELECT count(*) FROM public."PlatformAdmins";
COMMIT;
""").splitlines()
assert clinic_role[-2] == "0", clinic_role
platform_role = run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{platform_tenant_id}', true);
SELECT set_config('app.actor_role', 'platform_admin', true);
SELECT set_config('app.clinic_signature', '{platform_signature}', true);
SELECT count(*) FROM public."PlatformAdmins";
COMMIT;
""").splitlines()
assert int(platform_role[-2]) >= 1, platform_role
print("PASS: platform identity tables are isolated from clinic roles")

forged_platform_signature = rls_signature(clinic_a, "platform_admin")
forged_platform_visibility = run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic_a}', true);
SELECT set_config('app.actor_role', 'platform_admin', true);
SELECT set_config('app.clinic_signature', '{forged_platform_signature}', true);
SELECT (SELECT count(*) FROM public."PlatformAdmins") || '|' ||
       (SELECT count(*) FROM public."PlatformAuditEvents") || '|' ||
       (SELECT count(*) FROM public."SubscriptionPlans") || '|' ||
       (SELECT count(*) FROM public."ClinicSubscriptions") || '|' ||
       (SELECT count(*) FROM public."Clinics");
COMMIT;
""").splitlines()
assert forged_platform_visibility[-2] == "0|0|0|0|1", forged_platform_visibility
print("PASS: a signed platform_admin role cannot escalate from a clinic tenant ID")

assert run_psql(app_url, """
SELECT count(*) FROM public.dental_lookup_staff_for_login('CLINIC-A@EXAMPLE.INVALID')
""") == "1"
counts = run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{platform_tenant_id}', true);
SELECT set_config('app.actor_role', 'platform_admin', true);
SELECT set_config('app.clinic_signature', '{platform_signature}', true);
SELECT count(*) FROM public.dental_platform_clinic_staff_counts();
COMMIT;
""").splitlines()
assert int(counts[-2]) >= 2, counts
print("PASS: only approved SECURITY DEFINER functions expose login identity and grouped counts")


# Platform-only subscription tables and narrowly scoped first-owner provisioning.
provisioned_staff_id = str(uuid.uuid4())
provisioned_email = "RLS-PROVISIONED-" + uuid.uuid4().hex.upper() + "@EXAMPLE.INVALID"
run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{platform_tenant_id}', true);
SELECT set_config('app.actor_role', 'platform_admin', true);
SELECT set_config('app.clinic_signature', '{platform_signature}', true);
SELECT set_config('app.provisioning_clinic_id', '{clinic_a}', true);
INSERT INTO public."Staff"
    ("Id", "ClinicId", "Name", "EmailNormalized", "PasswordHash", "Role", "Active")
VALUES
    ('{provisioned_staff_id}', '{clinic_a}', 'RLS SYNTHETIC OWNER',
     '{provisioned_email}', 'SYNTHETIC HASH ONLY', 'owner', true);
COMMIT;
""")
run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{platform_tenant_id}', true);
SELECT set_config('app.actor_role', 'platform_admin', true);
SELECT set_config('app.clinic_signature', '{platform_signature}', true);
SELECT set_config('app.provisioning_clinic_id', '{clinic_a}', true);
INSERT INTO public."Staff"
    ("Id", "ClinicId", "Name", "EmailNormalized", "PasswordHash", "Role", "Active")
VALUES
    ('{uuid.uuid4()}', '{clinic_a}', 'RLS SECOND OWNER MUST FAIL',
     'RLS-SECOND-OWNER@example.invalid', 'SYNTHETIC HASH ONLY', 'owner', true);
COMMIT;
""", expect_success=False)
print("PASS: platform context can create exactly the first owner, not a second Staff row")

platform_cannot_read_staff = run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{platform_tenant_id}', true);
SELECT set_config('app.actor_role', 'platform_admin', true);
SELECT set_config('app.clinic_signature', '{platform_signature}', true);
SELECT count(*) FROM public."Staff" WHERE "EmailNormalized" = '{provisioned_email}';
COMMIT;
""").splitlines()
assert platform_cannot_read_staff[-2] == "0", platform_cannot_read_staff

# A platform context must not update or delete a clinic's Staff row.
run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{platform_tenant_id}', true);
SELECT set_config('app.actor_role', 'platform_admin', true);
SELECT set_config('app.clinic_signature', '{platform_signature}', true);
UPDATE public."Staff"
SET "Name" = 'RLS PLATFORM UPDATE MUST NOT APPLY'
WHERE "Id" = '{provisioned_staff_id}';
DELETE FROM public."Staff" WHERE "Id" = '{provisioned_staff_id}';
COMMIT;
""")
clinic_can_read_provisioned_owner = run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic_a}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{signature_a}', true);
SELECT count(*) || '|' || min("Name") FROM public."Staff" WHERE "EmailNormalized" = '{provisioned_email}';
COMMIT;
""").splitlines()
assert clinic_can_read_provisioned_owner[-2] == "1|RLS SYNTHETIC OWNER", clinic_can_read_provisioned_owner
email_exists_platform = run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{platform_tenant_id}', true);
SELECT set_config('app.actor_role', 'platform_admin', true);
SELECT set_config('app.clinic_signature', '{platform_signature}', true);
SELECT CASE WHEN public.dental_staff_email_exists('{provisioned_email}') THEN 'true' ELSE 'false' END;
COMMIT;
""").splitlines()
assert email_exists_platform[-2] == "true", email_exists_platform
email_exists_clinic = run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic_a}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{signature_a}', true);
SELECT CASE WHEN public.dental_staff_email_exists('{provisioned_email}') THEN 'true' ELSE 'false' END;
COMMIT;
""").splitlines()
assert email_exists_clinic[-2] == "false", email_exists_clinic
print("PASS: platform may provision one clinic owner but cannot read cross-clinic Staff rows")

plan_id = str(uuid.uuid4())
subscription_id = str(uuid.uuid4())
plan_code = "rls-smoke-" + uuid.uuid4().hex[:10]
run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{platform_tenant_id}', true);
SELECT set_config('app.actor_role', 'platform_admin', true);
SELECT set_config('app.clinic_signature', '{platform_signature}', true);
INSERT INTO public."SubscriptionPlans"
    ("Id", "Code", "Name", "Description", "MonthlyPriceMru", "MaxUsers",
     "Active", "CreatedAt", "UpdatedAt")
VALUES
    ('{plan_id}', '{plan_code}', 'RLS synthetic plan', NULL, 19.00, 3,
     true, now(), now());
INSERT INTO public."ClinicSubscriptions"
    ("Id", "ClinicId", "PlanId", "Status", "MonthlyPriceMru", "MaxUsers",
     "StartsAt", "TrialEndsAt", "EndsAt", "IsCurrent", "CreatedAt", "UpdatedAt")
VALUES
    ('{subscription_id}', '{clinic_a}', '{plan_id}', 'active', 19.00, 3,
     now(), NULL, NULL, true, now(), now());
COMMIT;
""")
clinic_subscription_visibility = run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic_a}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{signature_a}', true);
SELECT (SELECT count(*) FROM public."SubscriptionPlans") || '|' ||
       (SELECT count(*) FROM public."ClinicSubscriptions");
COMMIT;
""").splitlines()
assert clinic_subscription_visibility[-2] == "0|0", clinic_subscription_visibility
platform_subscription_visibility = run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{platform_tenant_id}', true);
SELECT set_config('app.actor_role', 'platform_admin', true);
SELECT set_config('app.clinic_signature', '{platform_signature}', true);
SELECT (SELECT count(*) FROM public."SubscriptionPlans") || '|' ||
       (SELECT count(*) FROM public."ClinicSubscriptions");
COMMIT;
""").splitlines()
assert platform_subscription_visibility[-2] == "1|1", platform_subscription_visibility

# Database constraints protect subscription invariants even if an API validation
# path is bypassed or a future writer is added.
run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{platform_tenant_id}', true);
SELECT set_config('app.actor_role', 'platform_admin', true);
SELECT set_config('app.clinic_signature', '{platform_signature}', true);
INSERT INTO public."SubscriptionPlans"
    ("Id", "Code", "Name", "MonthlyPriceMru", "MaxUsers", "Active", "CreatedAt", "UpdatedAt")
VALUES
    ('{uuid.uuid4()}', 'bad--plan', 'Invalid slug', 1.00, 1, true, now(), now());
COMMIT;
""", expect_success=False)
run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{platform_tenant_id}', true);
SELECT set_config('app.actor_role', 'platform_admin', true);
SELECT set_config('app.clinic_signature', '{platform_signature}', true);
INSERT INTO public."ClinicSubscriptions"
    ("Id", "ClinicId", "PlanId", "Status", "MonthlyPriceMru", "MaxUsers",
     "StartsAt", "IsCurrent", "CreatedAt", "UpdatedAt")
VALUES
    ('{uuid.uuid4()}', '{clinic_b}', '{plan_id}', 'trial', 1.00, 1,
     now(), true, now(), now());
COMMIT;
""", expect_success=False)
run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{platform_tenant_id}', true);
SELECT set_config('app.actor_role', 'platform_admin', true);
SELECT set_config('app.clinic_signature', '{platform_signature}', true);
INSERT INTO public."ClinicSubscriptions"
    ("Id", "ClinicId", "PlanId", "Status", "MonthlyPriceMru", "MaxUsers",
     "StartsAt", "TrialEndsAt", "EndsAt", "IsCurrent", "CreatedAt", "UpdatedAt")
VALUES
    ('{uuid.uuid4()}', '{clinic_b}', '{plan_id}', 'trial', 1.00, 1,
     now(), now() + interval '14 days', now() + interval '7 days', true, now(), now());
COMMIT;
""", expect_success=False)
print("PASS: database constraints reject malformed plan codes and invalid trial windows")

# A valid HMAC and platform_admin role are insufficient unless the reserved
# all-zero platform tenant ID is also used.
wrong_platform_signature = rls_signature(clinic_a, "platform_admin")
wrong_platform_context = run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic_a}', true);
SELECT set_config('app.actor_role', 'platform_admin', true);
SELECT set_config('app.clinic_signature', '{wrong_platform_signature}', true);
SELECT CASE WHEN public.dental_is_platform_admin() THEN 'true' ELSE 'false' END || '|' ||
       (SELECT count(*) FROM public."Clinics") || '|' ||
       (SELECT count(*) FROM public."SubscriptionPlans") || '|' ||
       (SELECT count(*) FROM public."ClinicSubscriptions");
COMMIT;
""").splitlines()
assert wrong_platform_context[-2] == "false|1|0|0", wrong_platform_context
print("PASS: platform-admin role cannot escape a clinic context without the reserved platform tenant ID")

run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic_a}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{signature_a}', true);
INSERT INTO public."SubscriptionPlans"
    ("Id", "Code", "Name", "MonthlyPriceMru", "MaxUsers", "Active", "CreatedAt", "UpdatedAt")
VALUES
    ('{uuid.uuid4()}', 'forbidden-clinic-plan', 'Forbidden', 1.00, 1, true, now(), now());
COMMIT;
""", expect_success=False)
run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic_a}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{signature_a}', true);
INSERT INTO public."ClinicSubscriptions"
    ("Id", "ClinicId", "PlanId", "Status", "MonthlyPriceMru", "MaxUsers",
     "StartsAt", "IsCurrent", "CreatedAt", "UpdatedAt")
VALUES
    ('{uuid.uuid4()}', '{clinic_a}', '{plan_id}', 'active', 1.00, 1,
     now(), true, now(), now());
COMMIT;
""", expect_success=False)
print("PASS: subscription plans and assignments are visible/writable only to signed platform admins")

# Audit and synchronization evidence is append-only even with valid signed contexts.
for operation in ("UPDATE", "DELETE"):
    if operation == "UPDATE":
        audit_sql = f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic_a}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{signature_a}', true);
UPDATE public."Audit" SET "Action" = 'RLS-TAMPER-ATTEMPT'
WHERE "ClinicId" = '{clinic_a}';
COMMIT;
"""
    else:
        audit_sql = f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic_a}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{signature_a}', true);
DELETE FROM public."Audit" WHERE "ClinicId" = '{clinic_a}';
COMMIT;
"""
    run_psql(app_url, audit_sql, expect_success=False)
print("PASS: clinic audit rows cannot be updated or deleted by dental_app")

for operation in ("UPDATE", "DELETE"):
    if operation == "UPDATE":
        platform_audit_sql = f"""
BEGIN;
SELECT set_config('app.clinic_id', '{platform_tenant_id}', true);
SELECT set_config('app.actor_role', 'platform_admin', true);
SELECT set_config('app.clinic_signature', '{platform_signature}', true);
UPDATE public."PlatformAuditEvents" SET "Reason" = 'RLS-TAMPER-ATTEMPT';
COMMIT;
"""
    else:
        platform_audit_sql = f"""
BEGIN;
SELECT set_config('app.clinic_id', '{platform_tenant_id}', true);
SELECT set_config('app.actor_role', 'platform_admin', true);
SELECT set_config('app.clinic_signature', '{platform_signature}', true);
DELETE FROM public."PlatformAuditEvents";
COMMIT;
"""
    run_psql(app_url, platform_audit_sql, expect_success=False)
print("PASS: platform audit events cannot be updated or deleted by dental_app")

run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic_a}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{signature_a}', true);
DELETE FROM public."SyncOperationReceipts" WHERE "Id" = '{receipt_a}';
COMMIT;
""", expect_success=False)
print("PASS: sync operation receipts cannot be deleted by dental_app")

for table in ("Audit", "PlatformAuditEvents", "SyncOperationReceipts"):
    run_psql(app_url, f'TRUNCATE TABLE public."{table}"', expect_success=False)
print("PASS: API role cannot TRUNCATE audit, sync evidence or journal lines")


print("All direct PostgreSQL RLS smoke tests passed.")
