-- Additive metadata table for private SeaweedFS/S3 objects.
-- Apply only after 20261121_postgres_rls_tenant_isolation.sql, as dental_migrator.
-- The API role receives SELECT/INSERT only; object deletion/retention is a separate reviewed workflow.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '180s';

DO $$
BEGIN
    IF current_user <> 'dental_migrator' THEN
        RAISE EXCEPTION 'Run this migration as dental_migrator, not %', current_user;
    END IF;
END
$$;

CREATE TABLE IF NOT EXISTS public."MedicalFiles" (
    "Id" uuid NOT NULL,
    "ClinicId" uuid NOT NULL,
    "PatientId" uuid NOT NULL,
    "UploadedById" uuid NOT NULL,
    "OperationId" uuid NOT NULL,
    "ObjectKey" character varying(200) NOT NULL,
    "OriginalFileName" character varying(180) NOT NULL,
    "ContentType" character varying(80) NOT NULL,
    "Sha256Hex" character varying(64) NOT NULL,
    "ByteLength" bigint NOT NULL,
    "CreatedAt" timestamp with time zone NOT NULL,
    CONSTRAINT "PK_MedicalFiles" PRIMARY KEY ("Id"),
    CONSTRAINT "CK_MedicalFiles_ByteLength" CHECK ("ByteLength" BETWEEN 1 AND 67108864),
    CONSTRAINT "CK_MedicalFiles_ContentType" CHECK ("ContentType" IN ('image/png', 'image/jpeg', 'application/pdf', 'application/dicom')),
    CONSTRAINT "CK_MedicalFiles_ObjectKey" CHECK ("ObjectKey" ~ '^medical-files/[0-9a-f]{32}
);

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'CK_MedicalFiles_ByteLength') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "CK_MedicalFiles_ByteLength"
            CHECK ("ByteLength" BETWEEN 1 AND 67108864) NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'CK_MedicalFiles_ContentType') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "CK_MedicalFiles_ContentType"
            CHECK ("ContentType" IN ('image/png', 'image/jpeg', 'application/pdf', 'application/dicom')) NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'CK_MedicalFiles_ObjectKey') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "CK_MedicalFiles_ObjectKey"
            CHECK ("ObjectKey" ~ '^medical-files/[0-9a-f]{32}
END
$$;

ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "CK_MedicalFiles_ByteLength";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "CK_MedicalFiles_ContentType";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "CK_MedicalFiles_ObjectKey";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "CK_MedicalFiles_Sha256Hex";

CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ClinicId_Id"
    ON public."MedicalFiles" ("ClinicId", "Id");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ClinicId_OperationId"
    ON public."MedicalFiles" ("ClinicId", "OperationId");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ObjectKey"
    ON public."MedicalFiles" ("ObjectKey");
CREATE INDEX IF NOT EXISTS "IX_MedicalFiles_ClinicId_PatientId_CreatedAt"
    ON public."MedicalFiles" ("ClinicId", "PatientId", "CreatedAt" DESC);

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Clinics_ClinicId') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "FK_MedicalFiles_Clinics_ClinicId"
            FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id") NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Patients_ClinicId_PatientId') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "FK_MedicalFiles_Patients_ClinicId_PatientId"
            FOREIGN KEY ("ClinicId", "PatientId")
            REFERENCES public."Patients" ("ClinicId", "Id") NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Staff_ClinicId_UploadedById') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "FK_MedicalFiles_Staff_ClinicId_UploadedById"
            FOREIGN KEY ("ClinicId", "UploadedById")
            REFERENCES public."Staff" ("ClinicId", "Id") NOT VALID;
    END IF;
END
$$;

ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Clinics_ClinicId";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Patients_ClinicId_PatientId";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Staff_ClinicId_UploadedById";

ALTER TABLE public."MedicalFiles" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."MedicalFiles" FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS clinic_isolation ON public."MedicalFiles";
CREATE POLICY clinic_isolation ON public."MedicalFiles"
    USING ("ClinicId" = (SELECT public.dental_current_clinic_id()))
    WITH CHECK ("ClinicId" = (SELECT public.dental_current_clinic_id()));

REVOKE ALL ON TABLE public."MedicalFiles" FROM PUBLIC;
REVOKE UPDATE, DELETE ON TABLE public."MedicalFiles" FROM dental_app;
GRANT SELECT, INSERT ON TABLE public."MedicalFiles" TO dental_app;

COMMIT;
),
    CONSTRAINT "CK_MedicalFiles_Sha256Hex" CHECK ("Sha256Hex" ~ '^[0-9A-F]{64}
);

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'CK_MedicalFiles_ByteLength') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "CK_MedicalFiles_ByteLength"
            CHECK ("ByteLength" BETWEEN 1 AND 67108864) NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'CK_MedicalFiles_ContentType') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "CK_MedicalFiles_ContentType"
            CHECK ("ContentType" IN ('image/png', 'image/jpeg', 'application/pdf', 'application/dicom')) NOT VALID;
    END IF;
END
$$;

ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "CK_MedicalFiles_ByteLength";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "CK_MedicalFiles_ContentType";

CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ClinicId_Id"
    ON public."MedicalFiles" ("ClinicId", "Id");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ClinicId_OperationId"
    ON public."MedicalFiles" ("ClinicId", "OperationId");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ObjectKey"
    ON public."MedicalFiles" ("ObjectKey");
CREATE INDEX IF NOT EXISTS "IX_MedicalFiles_ClinicId_PatientId_CreatedAt"
    ON public."MedicalFiles" ("ClinicId", "PatientId", "CreatedAt" DESC);

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Clinics_ClinicId') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "FK_MedicalFiles_Clinics_ClinicId"
            FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id") NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Patients_ClinicId_PatientId') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "FK_MedicalFiles_Patients_ClinicId_PatientId"
            FOREIGN KEY ("ClinicId", "PatientId")
            REFERENCES public."Patients" ("ClinicId", "Id") NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Staff_ClinicId_UploadedById') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "FK_MedicalFiles_Staff_ClinicId_UploadedById"
            FOREIGN KEY ("ClinicId", "UploadedById")
            REFERENCES public."Staff" ("ClinicId", "Id") NOT VALID;
    END IF;
END
$$;

ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Clinics_ClinicId";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Patients_ClinicId_PatientId";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Staff_ClinicId_UploadedById";

ALTER TABLE public."MedicalFiles" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."MedicalFiles" FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS clinic_isolation ON public."MedicalFiles";
CREATE POLICY clinic_isolation ON public."MedicalFiles"
    USING ("ClinicId" = (SELECT public.dental_current_clinic_id()))
    WITH CHECK ("ClinicId" = (SELECT public.dental_current_clinic_id()));

REVOKE ALL ON TABLE public."MedicalFiles" FROM PUBLIC;
REVOKE UPDATE, DELETE ON TABLE public."MedicalFiles" FROM dental_app;
GRANT SELECT, INSERT ON TABLE public."MedicalFiles" TO dental_app;

COMMIT;
)
);

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'CK_MedicalFiles_ByteLength') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "CK_MedicalFiles_ByteLength"
            CHECK ("ByteLength" BETWEEN 1 AND 67108864) NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'CK_MedicalFiles_ContentType') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "CK_MedicalFiles_ContentType"
            CHECK ("ContentType" IN ('image/png', 'image/jpeg', 'application/pdf', 'application/dicom')) NOT VALID;
    END IF;
END
$$;

ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "CK_MedicalFiles_ByteLength";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "CK_MedicalFiles_ContentType";

CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ClinicId_Id"
    ON public."MedicalFiles" ("ClinicId", "Id");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ClinicId_OperationId"
    ON public."MedicalFiles" ("ClinicId", "OperationId");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ObjectKey"
    ON public."MedicalFiles" ("ObjectKey");
CREATE INDEX IF NOT EXISTS "IX_MedicalFiles_ClinicId_PatientId_CreatedAt"
    ON public."MedicalFiles" ("ClinicId", "PatientId", "CreatedAt" DESC);

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Clinics_ClinicId') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "FK_MedicalFiles_Clinics_ClinicId"
            FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id") NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Patients_ClinicId_PatientId') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "FK_MedicalFiles_Patients_ClinicId_PatientId"
            FOREIGN KEY ("ClinicId", "PatientId")
            REFERENCES public."Patients" ("ClinicId", "Id") NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Staff_ClinicId_UploadedById') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "FK_MedicalFiles_Staff_ClinicId_UploadedById"
            FOREIGN KEY ("ClinicId", "UploadedById")
            REFERENCES public."Staff" ("ClinicId", "Id") NOT VALID;
    END IF;
END
$$;

ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Clinics_ClinicId";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Patients_ClinicId_PatientId";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Staff_ClinicId_UploadedById";

ALTER TABLE public."MedicalFiles" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."MedicalFiles" FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS clinic_isolation ON public."MedicalFiles";
CREATE POLICY clinic_isolation ON public."MedicalFiles"
    USING ("ClinicId" = (SELECT public.dental_current_clinic_id()))
    WITH CHECK ("ClinicId" = (SELECT public.dental_current_clinic_id()));

REVOKE ALL ON TABLE public."MedicalFiles" FROM PUBLIC;
REVOKE UPDATE, DELETE ON TABLE public."MedicalFiles" FROM dental_app;
GRANT SELECT, INSERT ON TABLE public."MedicalFiles" TO dental_app;

COMMIT;
) NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'CK_MedicalFiles_Sha256Hex') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "CK_MedicalFiles_Sha256Hex"
            CHECK ("Sha256Hex" ~ '^[0-9A-F]{64}
END
$$;

ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "CK_MedicalFiles_ByteLength";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "CK_MedicalFiles_ContentType";

CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ClinicId_Id"
    ON public."MedicalFiles" ("ClinicId", "Id");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ClinicId_OperationId"
    ON public."MedicalFiles" ("ClinicId", "OperationId");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ObjectKey"
    ON public."MedicalFiles" ("ObjectKey");
CREATE INDEX IF NOT EXISTS "IX_MedicalFiles_ClinicId_PatientId_CreatedAt"
    ON public."MedicalFiles" ("ClinicId", "PatientId", "CreatedAt" DESC);

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Clinics_ClinicId') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "FK_MedicalFiles_Clinics_ClinicId"
            FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id") NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Patients_ClinicId_PatientId') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "FK_MedicalFiles_Patients_ClinicId_PatientId"
            FOREIGN KEY ("ClinicId", "PatientId")
            REFERENCES public."Patients" ("ClinicId", "Id") NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Staff_ClinicId_UploadedById') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "FK_MedicalFiles_Staff_ClinicId_UploadedById"
            FOREIGN KEY ("ClinicId", "UploadedById")
            REFERENCES public."Staff" ("ClinicId", "Id") NOT VALID;
    END IF;
END
$$;

ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Clinics_ClinicId";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Patients_ClinicId_PatientId";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Staff_ClinicId_UploadedById";

ALTER TABLE public."MedicalFiles" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."MedicalFiles" FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS clinic_isolation ON public."MedicalFiles";
CREATE POLICY clinic_isolation ON public."MedicalFiles"
    USING ("ClinicId" = (SELECT public.dental_current_clinic_id()))
    WITH CHECK ("ClinicId" = (SELECT public.dental_current_clinic_id()));

REVOKE ALL ON TABLE public."MedicalFiles" FROM PUBLIC;
REVOKE UPDATE, DELETE ON TABLE public."MedicalFiles" FROM dental_app;
GRANT SELECT, INSERT ON TABLE public."MedicalFiles" TO dental_app;

COMMIT;
),
    CONSTRAINT "CK_MedicalFiles_Sha256Hex" CHECK ("Sha256Hex" ~ '^[0-9A-F]{64}
);

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'CK_MedicalFiles_ByteLength') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "CK_MedicalFiles_ByteLength"
            CHECK ("ByteLength" BETWEEN 1 AND 67108864) NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'CK_MedicalFiles_ContentType') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "CK_MedicalFiles_ContentType"
            CHECK ("ContentType" IN ('image/png', 'image/jpeg', 'application/pdf', 'application/dicom')) NOT VALID;
    END IF;
END
$$;

ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "CK_MedicalFiles_ByteLength";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "CK_MedicalFiles_ContentType";

CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ClinicId_Id"
    ON public."MedicalFiles" ("ClinicId", "Id");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ClinicId_OperationId"
    ON public."MedicalFiles" ("ClinicId", "OperationId");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ObjectKey"
    ON public."MedicalFiles" ("ObjectKey");
CREATE INDEX IF NOT EXISTS "IX_MedicalFiles_ClinicId_PatientId_CreatedAt"
    ON public."MedicalFiles" ("ClinicId", "PatientId", "CreatedAt" DESC);

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Clinics_ClinicId') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "FK_MedicalFiles_Clinics_ClinicId"
            FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id") NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Patients_ClinicId_PatientId') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "FK_MedicalFiles_Patients_ClinicId_PatientId"
            FOREIGN KEY ("ClinicId", "PatientId")
            REFERENCES public."Patients" ("ClinicId", "Id") NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Staff_ClinicId_UploadedById') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "FK_MedicalFiles_Staff_ClinicId_UploadedById"
            FOREIGN KEY ("ClinicId", "UploadedById")
            REFERENCES public."Staff" ("ClinicId", "Id") NOT VALID;
    END IF;
END
$$;

ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Clinics_ClinicId";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Patients_ClinicId_PatientId";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Staff_ClinicId_UploadedById";

ALTER TABLE public."MedicalFiles" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."MedicalFiles" FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS clinic_isolation ON public."MedicalFiles";
CREATE POLICY clinic_isolation ON public."MedicalFiles"
    USING ("ClinicId" = (SELECT public.dental_current_clinic_id()))
    WITH CHECK ("ClinicId" = (SELECT public.dental_current_clinic_id()));

REVOKE ALL ON TABLE public."MedicalFiles" FROM PUBLIC;
REVOKE UPDATE, DELETE ON TABLE public."MedicalFiles" FROM dental_app;
GRANT SELECT, INSERT ON TABLE public."MedicalFiles" TO dental_app;

COMMIT;
)
);

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'CK_MedicalFiles_ByteLength') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "CK_MedicalFiles_ByteLength"
            CHECK ("ByteLength" BETWEEN 1 AND 67108864) NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'CK_MedicalFiles_ContentType') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "CK_MedicalFiles_ContentType"
            CHECK ("ContentType" IN ('image/png', 'image/jpeg', 'application/pdf', 'application/dicom')) NOT VALID;
    END IF;
END
$$;

ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "CK_MedicalFiles_ByteLength";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "CK_MedicalFiles_ContentType";

CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ClinicId_Id"
    ON public."MedicalFiles" ("ClinicId", "Id");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ClinicId_OperationId"
    ON public."MedicalFiles" ("ClinicId", "OperationId");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ObjectKey"
    ON public."MedicalFiles" ("ObjectKey");
CREATE INDEX IF NOT EXISTS "IX_MedicalFiles_ClinicId_PatientId_CreatedAt"
    ON public."MedicalFiles" ("ClinicId", "PatientId", "CreatedAt" DESC);

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Clinics_ClinicId') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "FK_MedicalFiles_Clinics_ClinicId"
            FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id") NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Patients_ClinicId_PatientId') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "FK_MedicalFiles_Patients_ClinicId_PatientId"
            FOREIGN KEY ("ClinicId", "PatientId")
            REFERENCES public."Patients" ("ClinicId", "Id") NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Staff_ClinicId_UploadedById') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "FK_MedicalFiles_Staff_ClinicId_UploadedById"
            FOREIGN KEY ("ClinicId", "UploadedById")
            REFERENCES public."Staff" ("ClinicId", "Id") NOT VALID;
    END IF;
END
$$;

ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Clinics_ClinicId";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Patients_ClinicId_PatientId";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Staff_ClinicId_UploadedById";

ALTER TABLE public."MedicalFiles" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."MedicalFiles" FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS clinic_isolation ON public."MedicalFiles";
CREATE POLICY clinic_isolation ON public."MedicalFiles"
    USING ("ClinicId" = (SELECT public.dental_current_clinic_id()))
    WITH CHECK ("ClinicId" = (SELECT public.dental_current_clinic_id()));

REVOKE ALL ON TABLE public."MedicalFiles" FROM PUBLIC;
REVOKE UPDATE, DELETE ON TABLE public."MedicalFiles" FROM dental_app;
GRANT SELECT, INSERT ON TABLE public."MedicalFiles" TO dental_app;

COMMIT;
) NOT VALID;
    END IF;
END
$$;

ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "CK_MedicalFiles_ByteLength";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "CK_MedicalFiles_ContentType";

CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ClinicId_Id"
    ON public."MedicalFiles" ("ClinicId", "Id");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ClinicId_OperationId"
    ON public."MedicalFiles" ("ClinicId", "OperationId");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ObjectKey"
    ON public."MedicalFiles" ("ObjectKey");
CREATE INDEX IF NOT EXISTS "IX_MedicalFiles_ClinicId_PatientId_CreatedAt"
    ON public."MedicalFiles" ("ClinicId", "PatientId", "CreatedAt" DESC);

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Clinics_ClinicId') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "FK_MedicalFiles_Clinics_ClinicId"
            FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id") NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Patients_ClinicId_PatientId') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "FK_MedicalFiles_Patients_ClinicId_PatientId"
            FOREIGN KEY ("ClinicId", "PatientId")
            REFERENCES public."Patients" ("ClinicId", "Id") NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Staff_ClinicId_UploadedById') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "FK_MedicalFiles_Staff_ClinicId_UploadedById"
            FOREIGN KEY ("ClinicId", "UploadedById")
            REFERENCES public."Staff" ("ClinicId", "Id") NOT VALID;
    END IF;
END
$$;

ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Clinics_ClinicId";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Patients_ClinicId_PatientId";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Staff_ClinicId_UploadedById";

ALTER TABLE public."MedicalFiles" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."MedicalFiles" FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS clinic_isolation ON public."MedicalFiles";
CREATE POLICY clinic_isolation ON public."MedicalFiles"
    USING ("ClinicId" = (SELECT public.dental_current_clinic_id()))
    WITH CHECK ("ClinicId" = (SELECT public.dental_current_clinic_id()));

REVOKE ALL ON TABLE public."MedicalFiles" FROM PUBLIC;
REVOKE UPDATE, DELETE ON TABLE public."MedicalFiles" FROM dental_app;
GRANT SELECT, INSERT ON TABLE public."MedicalFiles" TO dental_app;

COMMIT;
),
    CONSTRAINT "CK_MedicalFiles_Sha256Hex" CHECK ("Sha256Hex" ~ '^[0-9A-F]{64}
);

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'CK_MedicalFiles_ByteLength') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "CK_MedicalFiles_ByteLength"
            CHECK ("ByteLength" BETWEEN 1 AND 67108864) NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'CK_MedicalFiles_ContentType') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "CK_MedicalFiles_ContentType"
            CHECK ("ContentType" IN ('image/png', 'image/jpeg', 'application/pdf', 'application/dicom')) NOT VALID;
    END IF;
END
$$;

ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "CK_MedicalFiles_ByteLength";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "CK_MedicalFiles_ContentType";

CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ClinicId_Id"
    ON public."MedicalFiles" ("ClinicId", "Id");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ClinicId_OperationId"
    ON public."MedicalFiles" ("ClinicId", "OperationId");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ObjectKey"
    ON public."MedicalFiles" ("ObjectKey");
CREATE INDEX IF NOT EXISTS "IX_MedicalFiles_ClinicId_PatientId_CreatedAt"
    ON public."MedicalFiles" ("ClinicId", "PatientId", "CreatedAt" DESC);

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Clinics_ClinicId') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "FK_MedicalFiles_Clinics_ClinicId"
            FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id") NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Patients_ClinicId_PatientId') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "FK_MedicalFiles_Patients_ClinicId_PatientId"
            FOREIGN KEY ("ClinicId", "PatientId")
            REFERENCES public."Patients" ("ClinicId", "Id") NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Staff_ClinicId_UploadedById') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "FK_MedicalFiles_Staff_ClinicId_UploadedById"
            FOREIGN KEY ("ClinicId", "UploadedById")
            REFERENCES public."Staff" ("ClinicId", "Id") NOT VALID;
    END IF;
END
$$;

ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Clinics_ClinicId";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Patients_ClinicId_PatientId";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Staff_ClinicId_UploadedById";

ALTER TABLE public."MedicalFiles" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."MedicalFiles" FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS clinic_isolation ON public."MedicalFiles";
CREATE POLICY clinic_isolation ON public."MedicalFiles"
    USING ("ClinicId" = (SELECT public.dental_current_clinic_id()))
    WITH CHECK ("ClinicId" = (SELECT public.dental_current_clinic_id()));

REVOKE ALL ON TABLE public."MedicalFiles" FROM PUBLIC;
REVOKE UPDATE, DELETE ON TABLE public."MedicalFiles" FROM dental_app;
GRANT SELECT, INSERT ON TABLE public."MedicalFiles" TO dental_app;

COMMIT;
)
);

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'CK_MedicalFiles_ByteLength') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "CK_MedicalFiles_ByteLength"
            CHECK ("ByteLength" BETWEEN 1 AND 67108864) NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'CK_MedicalFiles_ContentType') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "CK_MedicalFiles_ContentType"
            CHECK ("ContentType" IN ('image/png', 'image/jpeg', 'application/pdf', 'application/dicom')) NOT VALID;
    END IF;
END
$$;

ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "CK_MedicalFiles_ByteLength";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "CK_MedicalFiles_ContentType";

CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ClinicId_Id"
    ON public."MedicalFiles" ("ClinicId", "Id");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ClinicId_OperationId"
    ON public."MedicalFiles" ("ClinicId", "OperationId");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_MedicalFiles_ObjectKey"
    ON public."MedicalFiles" ("ObjectKey");
CREATE INDEX IF NOT EXISTS "IX_MedicalFiles_ClinicId_PatientId_CreatedAt"
    ON public."MedicalFiles" ("ClinicId", "PatientId", "CreatedAt" DESC);

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Clinics_ClinicId') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "FK_MedicalFiles_Clinics_ClinicId"
            FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id") NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Patients_ClinicId_PatientId') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "FK_MedicalFiles_Patients_ClinicId_PatientId"
            FOREIGN KEY ("ClinicId", "PatientId")
            REFERENCES public."Patients" ("ClinicId", "Id") NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public."MedicalFiles"'::regclass AND conname = 'FK_MedicalFiles_Staff_ClinicId_UploadedById') THEN
        ALTER TABLE public."MedicalFiles"
            ADD CONSTRAINT "FK_MedicalFiles_Staff_ClinicId_UploadedById"
            FOREIGN KEY ("ClinicId", "UploadedById")
            REFERENCES public."Staff" ("ClinicId", "Id") NOT VALID;
    END IF;
END
$$;

ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Clinics_ClinicId";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Patients_ClinicId_PatientId";
ALTER TABLE public."MedicalFiles" VALIDATE CONSTRAINT "FK_MedicalFiles_Staff_ClinicId_UploadedById";

ALTER TABLE public."MedicalFiles" ENABLE ROW LEVEL SECURITY;
ALTER TABLE public."MedicalFiles" FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS clinic_isolation ON public."MedicalFiles";
CREATE POLICY clinic_isolation ON public."MedicalFiles"
    USING ("ClinicId" = (SELECT public.dental_current_clinic_id()))
    WITH CHECK ("ClinicId" = (SELECT public.dental_current_clinic_id()));

REVOKE ALL ON TABLE public."MedicalFiles" FROM PUBLIC;
REVOKE UPDATE, DELETE ON TABLE public."MedicalFiles" FROM dental_app;
GRANT SELECT, INSERT ON TABLE public."MedicalFiles" TO dental_app;

COMMIT;
