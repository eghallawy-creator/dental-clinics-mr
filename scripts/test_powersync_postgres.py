#!/usr/bin/env python3
"""Execute every example Sync Stream against the real CI PostgreSQL schema.

The auth.parameter() function is a test-only shim backed by transaction-local
PostgreSQL settings. This validates SQL, real table/column names, tenant filters
and role predicates; it does not replace running the PowerSync Service itself.
"""
from datetime import datetime, timedelta, timezone
import os
from pathlib import Path
import uuid

import psycopg
from psycopg.rows import dict_row
import yaml

ROOT = Path(__file__).resolve().parents[1]
CONFIG = ROOT / "infra/powersync-clinical/sync-config.yaml.example"
ROLES = ("owner", "dentist", "assistant", "reception", "accountant")
ALLOWED = {
    "clinic_patients": {"owner", "dentist", "assistant", "reception"},
    "clinic_visits": {"owner", "dentist", "assistant"},
    "clinic_appointments": {"owner", "dentist", "reception"},
    "clinic_dental_chairs": {"owner", "dentist", "reception"},
    "clinic_dentist_resources": {"owner", "dentist", "reception"},
    "clinic_billing_patient_options": {"accountant"},
    "clinic_invoices": {"owner", "accountant", "reception"},
    "clinic_payments": {"owner", "accountant", "reception"},
    "clinic_medical_alerts": {"owner", "dentist", "assistant"},
    "clinic_tooth_findings": {"owner", "dentist", "assistant"},
    "clinic_treatment_plan": {"owner", "dentist", "assistant"},
    "clinic_lab_cases": {"owner", "dentist", "assistant"},
}

if os.environ.get("DENTAL_DEMO_SCHEMA") != "true" or os.environ.get("ASPNETCORE_ENVIRONMENT") != "Development":
    raise SystemExit("Refusing to run: this script is restricted to the synthetic Development database.")

connection_string = os.environ["ConnectionStrings__Default"]
parts = {}
for segment in connection_string.split(";"):
    if "=" in segment:
        key, value = segment.split("=", 1)
        parts[key.strip().lower()] = value.strip()
conninfo = " ".join(
    f"{key}={value}" for key, value in {
        "host": parts.get("host", "127.0.0.1"),
        "port": parts.get("port", "5432"),
        "dbname": parts.get("database", "dental_demo"),
        "user": parts.get("username", "dental_dev"),
        "password": parts.get("password", ""),
    }.items()
)

config = yaml.safe_load(CONFIG.read_text(encoding="utf-8"))
streams = config["streams"]
if set(streams) != set(ALLOWED):
    raise SystemExit(f"FAIL: stream list differs from test policy map: {sorted(streams)}")

def stable_id(label):
    return str(uuid.uuid5(uuid.NAMESPACE_URL, "dental-mr-powersync-ci:" + label))

def insert_fixture(cur, clinic_id, suffix):
    now = datetime.now(timezone.utc)
    ids = {
        "dentist": stable_id(f"dentist:{suffix}"),
        "patient": stable_id(f"patient:{suffix}"),
        "chair": stable_id(f"chair:{suffix}"),
        "visit": stable_id(f"visit:{suffix}"),
        "appointment": stable_id(f"appointment:{suffix}"),
        "invoice": stable_id(f"invoice:{suffix}"),
        "payment": stable_id(f"payment:{suffix}"),
        "medical_alert": stable_id(f"medical-alert:{suffix}"),
        "tooth_finding": stable_id(f"tooth-finding:{suffix}"),
        "treatment_plan_item": stable_id(f"treatment-plan:{suffix}"),
        "lab_case": stable_id(f"lab-case:{suffix}"),
    }

    cur.execute(
        '''INSERT INTO "Staff"
           ("Id","ClinicId","Name","EmailNormalized","PasswordHash","Role","Active")
           VALUES (%s,%s,%s,%s,%s,'dentist',true)
           ON CONFLICT ("Id") DO NOTHING''',
        (ids["dentist"], clinic_id, f"Sync Dentist {suffix}",
         f"SYNC-DENTIST-{suffix}@EXAMPLE.INVALID", "CI_ONLY_SYNTHETIC_HASH"),
    )
    cur.execute(
        '''INSERT INTO "Patients"
           ("Id","ClinicId","OperationId","Name","Phone","Version","UpdatedAt")
           VALUES (%s,%s,%s,%s,%s,1,%s)
           ON CONFLICT ("Id") DO NOTHING''',
        (ids["patient"], clinic_id, stable_id(f"patient-op:{suffix}"),
         f"FAKE SYNC PATIENT {suffix}", "00000000", now),
    )
    cur.execute(
        '''INSERT INTO "DentalChairs" ("Id","ClinicId","Name","Active")
           VALUES (%s,%s,%s,true) ON CONFLICT ("Id") DO NOTHING''',
        (ids["chair"], clinic_id, f"Sync Chair {suffix}"),
    )
    cur.execute(
        '''INSERT INTO "Visits"
           ("Id","ClinicId","OperationId","PatientId","DentistId","ToothFdi","ClinicalNote","OccurredAt")
           VALUES (%s,%s,%s,%s,%s,36,%s,%s) ON CONFLICT ("Id") DO NOTHING''',
        (ids["visit"], clinic_id, stable_id(f"visit-op:{suffix}"),
         ids["patient"], ids["dentist"], "SYNTHETIC STREAM TEST ONLY", now),
    )
    cur.execute(
        '''INSERT INTO "Appointments"
           ("Id","ClinicId","PatientId","OperationId","DentistId","ChairId",
            "StartsAt","EndsAt","Reason","Status","Version","CancelledAt")
           VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s,'scheduled',1,NULL)
           ON CONFLICT ("Id") DO NOTHING''',
        (ids["appointment"], clinic_id, ids["patient"],
         stable_id(f"appointment-op:{suffix}"), ids["dentist"], ids["chair"],
         now + timedelta(days=2), now + timedelta(days=2, minutes=30),
         "SYNTHETIC STREAM TEST"),
    )
    cur.execute(
        '''INSERT INTO "Invoices"
           ("Id","ClinicId","PatientId","OperationId","TotalMru","Description")
           VALUES (%s,%s,%s,%s,10.25,%s) ON CONFLICT ("Id") DO NOTHING''',
        (ids["invoice"], clinic_id, ids["patient"],
         stable_id(f"invoice-op:{suffix}"), "SYNTHETIC STREAM TEST"),
    )
    cur.execute(
        '''INSERT INTO "Payments"
           ("Id","ClinicId","InvoiceId","OperationId","AmountMru","Method")
           VALUES (%s,%s,%s,%s,1.25,'cash') ON CONFLICT ("Id") DO NOTHING''',
        (ids["payment"], clinic_id, ids["invoice"],
         stable_id(f"payment-op:{suffix}")),
    )
    cur.execute(
        '''INSERT INTO "MedicalAlerts"
           ("Id","ClinicId","PatientId","AuthorId","OperationId","Category","Name",
            "Details","Severity","Status","Version","RecordedAt","ResolvedAt")
           VALUES (%s,%s,%s,%s,%s,'allergy',%s,%s,'mild','active',1,%s,NULL)
           ON CONFLICT ("Id") DO NOTHING''',
        (ids["medical_alert"], clinic_id, ids["patient"], ids["dentist"],
         stable_id(f"alert-op:{suffix}"), "FAKE TEST ALLERGY",
         "SYNTHETIC TEST ONLY", now),
    )
    cur.execute(
        '''INSERT INTO "ToothFindings"
           ("Id","ClinicId","PatientId","AuthorId","OperationId","ToothFdi",
            "Surface","Condition","Note","RecordedAt")
           VALUES (%s,%s,%s,%s,%s,36,'all','caries','SYNTHETIC TEST ONLY',%s)
           ON CONFLICT ("Id") DO NOTHING''',
        (ids["tooth_finding"], clinic_id, ids["patient"], ids["dentist"],
         stable_id(f"finding-op:{suffix}"), now),
    )
    cur.execute(
        '''INSERT INTO "TreatmentPlanItems"
           ("Id","ClinicId","PatientId","AuthorId","OperationId","ToothFdi",
            "ProcedureName","FeeMru","Status","Version","CreatedAt","UpdatedAt")
           VALUES (%s,%s,%s,%s,%s,36,'FAKE TEST RESTORATION',12.50,
                   'planned',1,%s,%s) ON CONFLICT ("Id") DO NOTHING''',
        (ids["treatment_plan_item"], clinic_id, ids["patient"], ids["dentist"],
         stable_id(f"plan-op:{suffix}"), now, now),
    )
    cur.execute(
        '''INSERT INTO "LabCases"
           ("Id","ClinicId","PatientId","AuthorId","OperationId","LabName","CaseType",
            "ToothFdi","Shade","FeeMru","Note","Status","Version","SentAt","DueAt",
            "ReceivedAt","SeatedAt","CreatedAt")
           VALUES (%s,%s,%s,%s,%s,'FAKE TEST LAB','FAKE CROWN',36,'A2',15.75,
                   'SYNTHETIC TEST ONLY','sent',1,%s,NULL,NULL,NULL,%s)
           ON CONFLICT ("Id") DO NOTHING''',
        (ids["lab_case"], clinic_id, ids["patient"], ids["dentist"],
         stable_id(f"lab-op:{suffix}"), now, now),
    )
    return ids

with psycopg.connect(conninfo, row_factory=dict_row) as connection:
    with connection.cursor() as cur:
        cur.execute('''SELECT "ClinicId"::text AS clinic_id, "EmailNormalized"
                       FROM "Staff"
                       WHERE "EmailNormalized" IN
                       ('CLINIC-A@EXAMPLE.INVALID','CLINIC-B@EXAMPLE.INVALID')''')
        owners = {row["EmailNormalized"]: row["clinic_id"] for row in cur.fetchall()}
        if len(owners) != 2:
            raise SystemExit("FAIL: expected both synthetic clinic owner accounts")

        clinic_ids = {
            "a": owners["CLINIC-A@EXAMPLE.INVALID"],
            "b": owners["CLINIC-B@EXAMPLE.INVALID"],
        }
        fixtures = {
            suffix: insert_fixture(cur, clinic_id, suffix)
            for suffix, clinic_id in clinic_ids.items()
        }

        # Test-only implementation of PowerSync's auth.parameter() function.
        cur.execute("CREATE SCHEMA IF NOT EXISTS auth")
        cur.execute("""
            CREATE OR REPLACE FUNCTION auth.parameter(parameter_name text)
            RETURNS text LANGUAGE sql STABLE
            AS $$ SELECT current_setting('powersync.test.' || parameter_name, true) $$
        """)
    connection.commit()

    total = 0
    with connection.cursor() as cur:
        for stream_name, stream in streams.items():
            query = stream["query"]
            id_by_clinic = {
                "a": fixtures["a"][{
                    "clinic_patients": "patient",
                    "clinic_visits": "visit",
                    "clinic_appointments": "appointment",
                    "clinic_dental_chairs": "chair",
                    "clinic_dentist_resources": "dentist",
                    "clinic_billing_patient_options": "patient",
                    "clinic_invoices": "invoice",
                    "clinic_payments": "payment",
                    "clinic_medical_alerts": "medical_alert",
                    "clinic_tooth_findings": "tooth_finding",
                    "clinic_treatment_plan": "treatment_plan_item",
                    "clinic_lab_cases": "lab_case",
                }[stream_name]],
                "b": fixtures["b"][{
                    "clinic_patients": "patient",
                    "clinic_visits": "visit",
                    "clinic_appointments": "appointment",
                    "clinic_dental_chairs": "chair",
                    "clinic_dentist_resources": "dentist",
                    "clinic_billing_patient_options": "patient",
                    "clinic_invoices": "invoice",
                    "clinic_payments": "payment",
                    "clinic_medical_alerts": "medical_alert",
                    "clinic_tooth_findings": "tooth_finding",
                    "clinic_treatment_plan": "treatment_plan_item",
                    "clinic_lab_cases": "lab_case",
                }[stream_name]],
            }

            for suffix in ("a", "b"):
                for role in ROLES:
                    with connection.transaction():
                        cur.execute(
                            "SELECT set_config('powersync.test.clinic_id', %s, true)",
                            (clinic_ids[suffix],),
                        )
                        cur.execute(
                            "SELECT set_config('powersync.test.role', %s, true)",
                            (role,),
                        )
                        cur.execute(
                            "SELECT set_config('powersync.test.device_id', %s, true)",
                            (stable_id(f"device:{suffix}:{role}"),),
                        )
                        cur.execute(
                            "SELECT set_config('powersync.test.scope', %s, true)",
                            ("clinic_sync:read",),
                        )
                        rows = cur.execute(query).fetchall()
                    returned_ids = {str(row["id"]) for row in rows}
                    expected_id = id_by_clinic[suffix]
                    other_id = id_by_clinic["b" if suffix == "a" else "a"]

                    if expected_id not in returned_ids:
                        if role in ALLOWED[stream_name]:
                            raise AssertionError(
                                f"{stream_name}: {suffix}/{role} should see its own fixture"
                            )
                    elif role not in ALLOWED[stream_name]:
                        raise AssertionError(
                            f"{stream_name}: {suffix}/{role} saw a role-prohibited fixture"
                        )

                    if other_id in returned_ids:
                        raise AssertionError(
                            f"{stream_name}: {suffix}/{role} saw the other clinic's row"
                        )
                    total += 1
            print(f"PASS: {stream_name} clinic isolation and role filters")

    print(f"PASS: {len(streams)} streams checked across two clinics and five roles ({total} queries)")
