#!/usr/bin/env python3
"""Direct PostgreSQL RLS smoke tests. Uses synthetic rows and psql only."""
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
    run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic}', true);
SELECT set_config('app.actor_role', 'owner', true);
INSERT INTO public."Patients"
    ("Id", "ClinicId", "OperationId", "Name", "Version", "UpdatedAt")
VALUES
    ('{patient_id}', '{clinic}', '{operation_id}', '{name}', 1, now());
COMMIT;
""")

insert_patient(clinic_a, patient_a, operation_a, "RLS-SYNTHETIC-A")
insert_patient(clinic_b, patient_b, operation_b, "RLS-SYNTHETIC-B")

visible = run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic_a}', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT (SELECT count(*) FROM public."Patients" WHERE "Id" = '{patient_a}')
       || '|' ||
       (SELECT count(*) FROM public."Patients" WHERE "Id" = '{patient_b}');
COMMIT;
SELECT count(*) FROM public."Patients";
""").splitlines()
assert visible[-2] == "1|0", visible
assert visible[-1] == "0", visible
print("PASS: clinic A sees only A rows; SET LOCAL does not leak after COMMIT")

spoofed_id = str(uuid.uuid4())
run_psql(app_url, f"""
BEGIN;
SELECT set_config('app.clinic_id', '{clinic_a}', true);
SELECT set_config('app.actor_role', 'owner', true);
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

clinic_role = run_psql(app_url, """
BEGIN;
SELECT set_config('app.clinic_id', '00000000-0000-0000-0000-000000000000', true);
SELECT set_config('app.actor_role', 'owner', true);
SELECT count(*) FROM public."PlatformAdmins";
COMMIT;
""").splitlines()
assert clinic_role[-2] == "0", clinic_role
platform_role = run_psql(app_url, """
BEGIN;
SELECT set_config('app.clinic_id', '00000000-0000-0000-0000-000000000000', true);
SELECT set_config('app.actor_role', 'platform_admin', true);
SELECT count(*) FROM public."PlatformAdmins";
COMMIT;
""").splitlines()
assert int(platform_role[-2]) >= 1, platform_role
print("PASS: platform identity tables are isolated from clinic roles")

assert run_psql(app_url, """
SELECT count(*) FROM public.dental_lookup_staff_for_login('CLINIC-A@EXAMPLE.INVALID')
""") == "1"
counts = run_psql(app_url, """
SELECT count(*) FROM public.dental_platform_clinic_staff_counts()
""")
assert int(counts) >= 2, counts
print("PASS: only approved SECURITY DEFINER functions expose login identity and grouped counts")

print("All direct PostgreSQL RLS smoke tests passed.")
