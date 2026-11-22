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
clinic_b, _staff_b = b
assert clinic_a != clinic_b, "CI fixture clinics must be distinct"

role = run_psql(app_url, """
SELECT current_user || '|' ||
       rolsuper::text || '|' || rolbypassrls::text || '|' ||
       has_schema_privilege(current_user, 'public', 'CREATE')::text
FROM pg_roles WHERE rolname = current_user
""")
assert role == "dental_app|false|false|false", role
print("PASS: API connects with least-privilege dental_app role")

assert run_psql(app_url, 'SELECT count(*) FROM public."Patients"') == "0"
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

medical_file_id = str(uuid.uuid4())
medical_operation_id = str(uuid.uuid4())
medical_object_key = "medical-files/" + uuid.uuid4().hex
medical_sha = "A" * 64
foreign_sha = "B" * 64
run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic_a}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{signature_a}', true);
INSERT INTO public."MedicalFiles"
    ("Id", "ClinicId", "PatientId", "UploadedById", "OperationId", "ObjectKey",
     "OriginalFileName", "ContentType", "Sha256Hex", "ByteLength", "CreatedAt")
VALUES
    ('{medical_file_id}', '{clinic_a}', '{patient_a}', '{staff_a}', '{medical_operation_id}',
     '{medical_object_key}', 'synthetic.png', 'image/png', '{medical_sha}', 68, now());
COMMIT;
""")
assert run_psql(app_url, 'SELECT count(*) FROM public."MedicalFiles"') == "0"
print("PASS: MedicalFiles fails closed without tenant context")

medical_policy_shape = run_psql(admin_url, """
SELECT count(*)
FROM pg_policy p
WHERE p.polrelid = 'public."MedicalFiles"'::regclass
  AND p.polcmd = '*'
  AND (
      (p.polname = 'clinic_isolation'
       AND p.polpermissive
       AND cardinality(p.polroles) = 2
       AND 'dental_app'::regrole::oid = ANY (p.polroles)
       AND 'dental_migrator'::regrole::oid = ANY (p.polroles)
       AND coalesce(pg_get_expr(p.polqual, p.polrelid), '') LIKE '%dental_current_clinic_id%'
       AND coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '') LIKE '%dental_current_clinic_id%')
      OR
      (p.polname = 'clinic_isolation_floor'
       AND NOT p.polpermissive
       AND p.polroles = ARRAY[0::oid]
       AND coalesce(pg_get_expr(p.polqual, p.polrelid), '') LIKE '%dental_current_clinic_id%'
       AND coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '') LIKE '%dental_current_clinic_id%')
  )
""")
assert medical_policy_shape == "2", medical_policy_shape
print("PASS: MedicalFiles has both the permissive app/migrator policy and restrictive PUBLIC tenant floor")
file_visibility = run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic_a}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{signature_a}', true);
SELECT (SELECT count(*) FROM public."MedicalFiles" WHERE "Id" = '{medical_file_id}')
       || '|' || (SELECT count(*) FROM public.\"MedicalFiles\" WHERE \"ClinicId\" = '{clinic_b}');
COMMIT;
SELECT count(*) FROM public."MedicalFiles";
""").splitlines()
assert "1|0" in file_visibility and file_visibility[-1] == "0", file_visibility
print("PASS: MedicalFiles RLS isolates object metadata to its clinic")
run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic_a}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT set_config('app.clinic_signature', '{signature_a}', true);
INSERT INTO public."MedicalFiles"
    ("Id", "ClinicId", "PatientId", "UploadedById", "OperationId", "ObjectKey",
     "OriginalFileName", "ContentType", "Sha256Hex", "ByteLength", "CreatedAt")
VALUES
    ('{uuid.uuid4()}', '{clinic_a}', '{patient_b}', '{staff_a}', '{uuid.uuid4()}',
     'medical-files/' || '{uuid.uuid4().hex}', 'foreign.png', 'image/png', '{foreign_sha}', 68, now());
COMMIT;
""", expect_success=False)
print("PASS: composite foreign key prevents a clinic attaching another clinic patient file")
run_psql(app_url, 'ALTER TABLE public."MedicalFiles" DISABLE ROW LEVEL SECURITY', expect_success=False)
print("PASS: API role cannot disable MedicalFiles RLS")
assert run_psql(migrator_url, 'SELECT count(*) FROM public."MedicalFiles"') == "0"
print("PASS: FORCE RLS also applies to the migrator table owner without tenant context")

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

print("All direct PostgreSQL RLS smoke tests passed.")
