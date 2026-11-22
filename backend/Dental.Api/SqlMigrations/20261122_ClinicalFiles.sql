-- Idempotent PostgreSQL schema addition for clinic-scoped object metadata.
-- Apply through the controlled migration runner before enabling ObjectStorage in production.
-- This script creates metadata only; it never copies or deletes object bytes.
BEGIN;

CREATE TABLE IF NOT EXISTS "ClinicalFiles" (
    "Id" uuid NOT NULL,
    "ClinicId" uuid NOT NULL,
    "PatientId" uuid NOT NULL,
    "AuthorId" uuid NOT NULL,
    "OperationId" uuid NOT NULL,
    "MediaType" character varying(120) NOT NULL,
    "ByteLength" bigint NOT NULL,
    "Sha256Hex" character varying(64) NOT NULL,
    "CiphertextByteLength" bigint NOT NULL DEFAULT 0,
    "CiphertextSha256Hex" character varying(64) NOT NULL DEFAULT '',
    "EncryptionKeyId" character varying(2048) NOT NULL DEFAULT '',
    "EncryptedDataKeyBase64" text NOT NULL DEFAULT '',
    "EncryptionAlgorithm" character varying(64) NOT NULL DEFAULT '',
    "State" character varying(24) NOT NULL,
    "CreatedAt" timestamp with time zone NOT NULL,
    "VerifiedAt" timestamp with time zone NULL,
    "Version" integer NOT NULL DEFAULT 1,
    CONSTRAINT "PK_ClinicalFiles" PRIMARY KEY ("Id"),
    CONSTRAINT "CK_ClinicalFiles_ByteLength_Positive" CHECK ("ByteLength" > 0),
    CONSTRAINT "CK_ClinicalFiles_Sha256Hex" CHECK ("Sha256Hex" ~ '^[0-9A-Fa-f]{64}
    CONSTRAINT "CK_ClinicalFiles_State" CHECK ("State" IN ('uploading','quarantined','scanning','available','rejected','failed')),
    CONSTRAINT "CK_ClinicalFiles_Version_Positive" CHECK ("Version" >= 1)
);

-- Upgrade an existing early ClinicalFiles table idempotently.
ALTER TABLE "ClinicalFiles"
    ADD COLUMN IF NOT EXISTS "CiphertextByteLength" bigint NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS "CiphertextSha256Hex" character varying(64) NOT NULL DEFAULT '',
    ADD COLUMN IF NOT EXISTS "EncryptionKeyId" character varying(2048) NOT NULL DEFAULT '',
    ADD COLUMN IF NOT EXISTS "EncryptedDataKeyBase64" text NOT NULL DEFAULT '',
    ADD COLUMN IF NOT EXISTS "EncryptionAlgorithm" character varying(64) NOT NULL DEFAULT '';

DO $clinical_file_encryption_constraints$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'CK_ClinicalFiles_CiphertextLength' AND conrelid = '"ClinicalFiles"'::regclass) THEN
        ALTER TABLE "ClinicalFiles" ADD CONSTRAINT "CK_ClinicalFiles_CiphertextLength"
            CHECK ("CiphertextByteLength" >= 0);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'CK_ClinicalFiles_CiphertextSha256Hex' AND conrelid = '"ClinicalFiles"'::regclass) THEN
        ALTER TABLE "ClinicalFiles" ADD CONSTRAINT "CK_ClinicalFiles_CiphertextSha256Hex"
            CHECK ("CiphertextSha256Hex" = '' OR "CiphertextSha256Hex" ~ '^[0-9A-Fa-f]{64} prevent metadata from pointing at another
-- clinic's patient even if an application-level check is accidentally bypassed.
CREATE UNIQUE INDEX IF NOT EXISTS "IX_Patients_ClinicId_Id"
    ON "Patients" ("ClinicId", "Id");

CREATE UNIQUE INDEX IF NOT EXISTS "IX_Staff_ClinicId_Id"
    ON "Staff" ("ClinicId", "Id");

CREATE UNIQUE INDEX IF NOT EXISTS "IX_ClinicalFiles_ClinicId_Id"
    ON "ClinicalFiles" ("ClinicId", "Id");

DO $clinical_files$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'FK_ClinicalFiles_Clinics_ClinicId'
          AND conrelid = '"ClinicalFiles"'::regclass
    ) THEN
        ALTER TABLE "ClinicalFiles"
            ADD CONSTRAINT "FK_ClinicalFiles_Clinics_ClinicId"
            FOREIGN KEY ("ClinicId") REFERENCES "Clinics" ("Id")
            ON DELETE RESTRICT;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'FK_ClinicalFiles_Patients_ClinicId_PatientId'
          AND conrelid = '"ClinicalFiles"'::regclass
    ) THEN
        ALTER TABLE "ClinicalFiles"
            ADD CONSTRAINT "FK_ClinicalFiles_Patients_ClinicId_PatientId"
            FOREIGN KEY ("ClinicId", "PatientId")
            REFERENCES "Patients" ("ClinicId", "Id")
            ON DELETE RESTRICT;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'FK_ClinicalFiles_Staff_ClinicId_AuthorId'
          AND conrelid = '"ClinicalFiles"'::regclass
    ) THEN
        ALTER TABLE "ClinicalFiles"
            ADD CONSTRAINT "FK_ClinicalFiles_Staff_ClinicId_AuthorId"
            FOREIGN KEY ("ClinicId", "AuthorId")
            REFERENCES "Staff" ("ClinicId", "Id")
            ON DELETE RESTRICT;
    END IF;
END $clinical_files$;

CREATE UNIQUE INDEX IF NOT EXISTS "IX_ClinicalFiles_TenantId_OperationId"
    ON "ClinicalFiles" ("ClinicId", "OperationId");

CREATE INDEX IF NOT EXISTS "IX_ClinicalFiles_TenantId_PatientId_CreatedAt"
    ON "ClinicalFiles" ("ClinicId", "PatientId", "CreatedAt" DESC);

COMMIT;
),
    CONSTRAINT "CK_ClinicalFiles_CiphertextLength" CHECK ("CiphertextByteLength" >= 0),
    CONSTRAINT "CK_ClinicalFiles_CiphertextSha256Hex" CHECK ("CiphertextSha256Hex" = '' OR "CiphertextSha256Hex" ~ '^[0-9A-Fa-f]{64}
    CONSTRAINT "CK_ClinicalFiles_State" CHECK ("State" IN ('uploading','quarantined','scanning','available','rejected','failed')),
    CONSTRAINT "CK_ClinicalFiles_Version_Positive" CHECK ("Version" >= 1)
);

-- Composite tenant-aware references prevent metadata from pointing at another
-- clinic's patient even if an application-level check is accidentally bypassed.
CREATE UNIQUE INDEX IF NOT EXISTS "IX_Patients_ClinicId_Id"
    ON "Patients" ("ClinicId", "Id");

CREATE UNIQUE INDEX IF NOT EXISTS "IX_Staff_ClinicId_Id"
    ON "Staff" ("ClinicId", "Id");

CREATE UNIQUE INDEX IF NOT EXISTS "IX_ClinicalFiles_ClinicId_Id"
    ON "ClinicalFiles" ("ClinicId", "Id");

DO $clinical_files$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'FK_ClinicalFiles_Clinics_ClinicId'
          AND conrelid = '"ClinicalFiles"'::regclass
    ) THEN
        ALTER TABLE "ClinicalFiles"
            ADD CONSTRAINT "FK_ClinicalFiles_Clinics_ClinicId"
            FOREIGN KEY ("ClinicId") REFERENCES "Clinics" ("Id")
            ON DELETE RESTRICT;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'FK_ClinicalFiles_Patients_ClinicId_PatientId'
          AND conrelid = '"ClinicalFiles"'::regclass
    ) THEN
        ALTER TABLE "ClinicalFiles"
            ADD CONSTRAINT "FK_ClinicalFiles_Patients_ClinicId_PatientId"
            FOREIGN KEY ("ClinicId", "PatientId")
            REFERENCES "Patients" ("ClinicId", "Id")
            ON DELETE RESTRICT;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'FK_ClinicalFiles_Staff_ClinicId_AuthorId'
          AND conrelid = '"ClinicalFiles"'::regclass
    ) THEN
        ALTER TABLE "ClinicalFiles"
            ADD CONSTRAINT "FK_ClinicalFiles_Staff_ClinicId_AuthorId"
            FOREIGN KEY ("ClinicId", "AuthorId")
            REFERENCES "Staff" ("ClinicId", "Id")
            ON DELETE RESTRICT;
    END IF;
END $clinical_files$;

CREATE UNIQUE INDEX IF NOT EXISTS "IX_ClinicalFiles_TenantId_OperationId"
    ON "ClinicalFiles" ("ClinicId", "OperationId");

CREATE INDEX IF NOT EXISTS "IX_ClinicalFiles_TenantId_PatientId_CreatedAt"
    ON "ClinicalFiles" ("ClinicId", "PatientId", "CreatedAt" DESC);

COMMIT;
),
    CONSTRAINT "CK_ClinicalFiles_State" CHECK ("State" IN ('uploading','quarantined','scanning','available','rejected','failed')),
    CONSTRAINT "CK_ClinicalFiles_Version_Positive" CHECK ("Version" >= 1)
);

-- Composite tenant-aware references prevent metadata from pointing at another
-- clinic's patient even if an application-level check is accidentally bypassed.
CREATE UNIQUE INDEX IF NOT EXISTS "IX_Patients_ClinicId_Id"
    ON "Patients" ("ClinicId", "Id");

CREATE UNIQUE INDEX IF NOT EXISTS "IX_Staff_ClinicId_Id"
    ON "Staff" ("ClinicId", "Id");

CREATE UNIQUE INDEX IF NOT EXISTS "IX_ClinicalFiles_ClinicId_Id"
    ON "ClinicalFiles" ("ClinicId", "Id");

DO $clinical_files$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'FK_ClinicalFiles_Clinics_ClinicId'
          AND conrelid = '"ClinicalFiles"'::regclass
    ) THEN
        ALTER TABLE "ClinicalFiles"
            ADD CONSTRAINT "FK_ClinicalFiles_Clinics_ClinicId"
            FOREIGN KEY ("ClinicId") REFERENCES "Clinics" ("Id")
            ON DELETE RESTRICT;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'FK_ClinicalFiles_Patients_ClinicId_PatientId'
          AND conrelid = '"ClinicalFiles"'::regclass
    ) THEN
        ALTER TABLE "ClinicalFiles"
            ADD CONSTRAINT "FK_ClinicalFiles_Patients_ClinicId_PatientId"
            FOREIGN KEY ("ClinicId", "PatientId")
            REFERENCES "Patients" ("ClinicId", "Id")
            ON DELETE RESTRICT;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'FK_ClinicalFiles_Staff_ClinicId_AuthorId'
          AND conrelid = '"ClinicalFiles"'::regclass
    ) THEN
        ALTER TABLE "ClinicalFiles"
            ADD CONSTRAINT "FK_ClinicalFiles_Staff_ClinicId_AuthorId"
            FOREIGN KEY ("ClinicId", "AuthorId")
            REFERENCES "Staff" ("ClinicId", "Id")
            ON DELETE RESTRICT;
    END IF;
END $clinical_files$;

CREATE UNIQUE INDEX IF NOT EXISTS "IX_ClinicalFiles_TenantId_OperationId"
    ON "ClinicalFiles" ("ClinicId", "OperationId");

CREATE INDEX IF NOT EXISTS "IX_ClinicalFiles_TenantId_PatientId_CreatedAt"
    ON "ClinicalFiles" ("ClinicId", "PatientId", "CreatedAt" DESC);

COMMIT;
);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'CK_ClinicalFiles_EncryptionWhenAvailable' AND conrelid = '"ClinicalFiles"'::regclass) THEN
        ALTER TABLE "ClinicalFiles" ADD CONSTRAINT "CK_ClinicalFiles_EncryptionWhenAvailable"
            CHECK ("State" <> 'available' OR
                ("CiphertextByteLength" > 0 AND "CiphertextSha256Hex" ~ '^[0-9A-Fa-f]{64} prevent metadata from pointing at another
-- clinic's patient even if an application-level check is accidentally bypassed.
CREATE UNIQUE INDEX IF NOT EXISTS "IX_Patients_ClinicId_Id"
    ON "Patients" ("ClinicId", "Id");

CREATE UNIQUE INDEX IF NOT EXISTS "IX_Staff_ClinicId_Id"
    ON "Staff" ("ClinicId", "Id");

CREATE UNIQUE INDEX IF NOT EXISTS "IX_ClinicalFiles_ClinicId_Id"
    ON "ClinicalFiles" ("ClinicId", "Id");

DO $clinical_files$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'FK_ClinicalFiles_Clinics_ClinicId'
          AND conrelid = '"ClinicalFiles"'::regclass
    ) THEN
        ALTER TABLE "ClinicalFiles"
            ADD CONSTRAINT "FK_ClinicalFiles_Clinics_ClinicId"
            FOREIGN KEY ("ClinicId") REFERENCES "Clinics" ("Id")
            ON DELETE RESTRICT;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'FK_ClinicalFiles_Patients_ClinicId_PatientId'
          AND conrelid = '"ClinicalFiles"'::regclass
    ) THEN
        ALTER TABLE "ClinicalFiles"
            ADD CONSTRAINT "FK_ClinicalFiles_Patients_ClinicId_PatientId"
            FOREIGN KEY ("ClinicId", "PatientId")
            REFERENCES "Patients" ("ClinicId", "Id")
            ON DELETE RESTRICT;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'FK_ClinicalFiles_Staff_ClinicId_AuthorId'
          AND conrelid = '"ClinicalFiles"'::regclass
    ) THEN
        ALTER TABLE "ClinicalFiles"
            ADD CONSTRAINT "FK_ClinicalFiles_Staff_ClinicId_AuthorId"
            FOREIGN KEY ("ClinicId", "AuthorId")
            REFERENCES "Staff" ("ClinicId", "Id")
            ON DELETE RESTRICT;
    END IF;
END $clinical_files$;

CREATE UNIQUE INDEX IF NOT EXISTS "IX_ClinicalFiles_TenantId_OperationId"
    ON "ClinicalFiles" ("ClinicId", "OperationId");

CREATE INDEX IF NOT EXISTS "IX_ClinicalFiles_TenantId_PatientId_CreatedAt"
    ON "ClinicalFiles" ("ClinicId", "PatientId", "CreatedAt" DESC);

COMMIT;
),
    CONSTRAINT "CK_ClinicalFiles_CiphertextLength" CHECK ("CiphertextByteLength" >= 0),
    CONSTRAINT "CK_ClinicalFiles_CiphertextSha256Hex" CHECK ("CiphertextSha256Hex" = '' OR "CiphertextSha256Hex" ~ '^[0-9A-Fa-f]{64}
    CONSTRAINT "CK_ClinicalFiles_State" CHECK ("State" IN ('uploading','quarantined','scanning','available','rejected','failed')),
    CONSTRAINT "CK_ClinicalFiles_Version_Positive" CHECK ("Version" >= 1)
);

-- Composite tenant-aware references prevent metadata from pointing at another
-- clinic's patient even if an application-level check is accidentally bypassed.
CREATE UNIQUE INDEX IF NOT EXISTS "IX_Patients_ClinicId_Id"
    ON "Patients" ("ClinicId", "Id");

CREATE UNIQUE INDEX IF NOT EXISTS "IX_Staff_ClinicId_Id"
    ON "Staff" ("ClinicId", "Id");

CREATE UNIQUE INDEX IF NOT EXISTS "IX_ClinicalFiles_ClinicId_Id"
    ON "ClinicalFiles" ("ClinicId", "Id");

DO $clinical_files$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'FK_ClinicalFiles_Clinics_ClinicId'
          AND conrelid = '"ClinicalFiles"'::regclass
    ) THEN
        ALTER TABLE "ClinicalFiles"
            ADD CONSTRAINT "FK_ClinicalFiles_Clinics_ClinicId"
            FOREIGN KEY ("ClinicId") REFERENCES "Clinics" ("Id")
            ON DELETE RESTRICT;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'FK_ClinicalFiles_Patients_ClinicId_PatientId'
          AND conrelid = '"ClinicalFiles"'::regclass
    ) THEN
        ALTER TABLE "ClinicalFiles"
            ADD CONSTRAINT "FK_ClinicalFiles_Patients_ClinicId_PatientId"
            FOREIGN KEY ("ClinicId", "PatientId")
            REFERENCES "Patients" ("ClinicId", "Id")
            ON DELETE RESTRICT;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'FK_ClinicalFiles_Staff_ClinicId_AuthorId'
          AND conrelid = '"ClinicalFiles"'::regclass
    ) THEN
        ALTER TABLE "ClinicalFiles"
            ADD CONSTRAINT "FK_ClinicalFiles_Staff_ClinicId_AuthorId"
            FOREIGN KEY ("ClinicId", "AuthorId")
            REFERENCES "Staff" ("ClinicId", "Id")
            ON DELETE RESTRICT;
    END IF;
END $clinical_files$;

CREATE UNIQUE INDEX IF NOT EXISTS "IX_ClinicalFiles_TenantId_OperationId"
    ON "ClinicalFiles" ("ClinicId", "OperationId");

CREATE INDEX IF NOT EXISTS "IX_ClinicalFiles_TenantId_PatientId_CreatedAt"
    ON "ClinicalFiles" ("ClinicId", "PatientId", "CreatedAt" DESC);

COMMIT;
),
    CONSTRAINT "CK_ClinicalFiles_State" CHECK ("State" IN ('uploading','quarantined','scanning','available','rejected','failed')),
    CONSTRAINT "CK_ClinicalFiles_Version_Positive" CHECK ("Version" >= 1)
);

-- Composite tenant-aware references prevent metadata from pointing at another
-- clinic's patient even if an application-level check is accidentally bypassed.
CREATE UNIQUE INDEX IF NOT EXISTS "IX_Patients_ClinicId_Id"
    ON "Patients" ("ClinicId", "Id");

CREATE UNIQUE INDEX IF NOT EXISTS "IX_Staff_ClinicId_Id"
    ON "Staff" ("ClinicId", "Id");

CREATE UNIQUE INDEX IF NOT EXISTS "IX_ClinicalFiles_ClinicId_Id"
    ON "ClinicalFiles" ("ClinicId", "Id");

DO $clinical_files$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'FK_ClinicalFiles_Clinics_ClinicId'
          AND conrelid = '"ClinicalFiles"'::regclass
    ) THEN
        ALTER TABLE "ClinicalFiles"
            ADD CONSTRAINT "FK_ClinicalFiles_Clinics_ClinicId"
            FOREIGN KEY ("ClinicId") REFERENCES "Clinics" ("Id")
            ON DELETE RESTRICT;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'FK_ClinicalFiles_Patients_ClinicId_PatientId'
          AND conrelid = '"ClinicalFiles"'::regclass
    ) THEN
        ALTER TABLE "ClinicalFiles"
            ADD CONSTRAINT "FK_ClinicalFiles_Patients_ClinicId_PatientId"
            FOREIGN KEY ("ClinicId", "PatientId")
            REFERENCES "Patients" ("ClinicId", "Id")
            ON DELETE RESTRICT;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'FK_ClinicalFiles_Staff_ClinicId_AuthorId'
          AND conrelid = '"ClinicalFiles"'::regclass
    ) THEN
        ALTER TABLE "ClinicalFiles"
            ADD CONSTRAINT "FK_ClinicalFiles_Staff_ClinicId_AuthorId"
            FOREIGN KEY ("ClinicId", "AuthorId")
            REFERENCES "Staff" ("ClinicId", "Id")
            ON DELETE RESTRICT;
    END IF;
END $clinical_files$;

CREATE UNIQUE INDEX IF NOT EXISTS "IX_ClinicalFiles_TenantId_OperationId"
    ON "ClinicalFiles" ("ClinicId", "OperationId");

CREATE INDEX IF NOT EXISTS "IX_ClinicalFiles_TenantId_PatientId_CreatedAt"
    ON "ClinicalFiles" ("ClinicId", "PatientId", "CreatedAt" DESC);

COMMIT;

                 AND "EncryptionKeyId" <> '' AND "EncryptedDataKeyBase64" <> ''
                 AND "EncryptionAlgorithm" = 'AES-256-GCM-DCL1'));
    END IF;
END $clinical_file_encryption_constraints$;

-- Composite tenant-aware references prevent metadata from pointing at another
-- clinic's patient even if an application-level check is accidentally bypassed.
CREATE UNIQUE INDEX IF NOT EXISTS "IX_Patients_ClinicId_Id"
    ON "Patients" ("ClinicId", "Id");

CREATE UNIQUE INDEX IF NOT EXISTS "IX_Staff_ClinicId_Id"
    ON "Staff" ("ClinicId", "Id");

CREATE UNIQUE INDEX IF NOT EXISTS "IX_ClinicalFiles_ClinicId_Id"
    ON "ClinicalFiles" ("ClinicId", "Id");

DO $clinical_files$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'FK_ClinicalFiles_Clinics_ClinicId'
          AND conrelid = '"ClinicalFiles"'::regclass
    ) THEN
        ALTER TABLE "ClinicalFiles"
            ADD CONSTRAINT "FK_ClinicalFiles_Clinics_ClinicId"
            FOREIGN KEY ("ClinicId") REFERENCES "Clinics" ("Id")
            ON DELETE RESTRICT;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'FK_ClinicalFiles_Patients_ClinicId_PatientId'
          AND conrelid = '"ClinicalFiles"'::regclass
    ) THEN
        ALTER TABLE "ClinicalFiles"
            ADD CONSTRAINT "FK_ClinicalFiles_Patients_ClinicId_PatientId"
            FOREIGN KEY ("ClinicId", "PatientId")
            REFERENCES "Patients" ("ClinicId", "Id")
            ON DELETE RESTRICT;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'FK_ClinicalFiles_Staff_ClinicId_AuthorId'
          AND conrelid = '"ClinicalFiles"'::regclass
    ) THEN
        ALTER TABLE "ClinicalFiles"
            ADD CONSTRAINT "FK_ClinicalFiles_Staff_ClinicId_AuthorId"
            FOREIGN KEY ("ClinicId", "AuthorId")
            REFERENCES "Staff" ("ClinicId", "Id")
            ON DELETE RESTRICT;
    END IF;
END $clinical_files$;

CREATE UNIQUE INDEX IF NOT EXISTS "IX_ClinicalFiles_TenantId_OperationId"
    ON "ClinicalFiles" ("ClinicId", "OperationId");

CREATE INDEX IF NOT EXISTS "IX_ClinicalFiles_TenantId_PatientId_CreatedAt"
    ON "ClinicalFiles" ("ClinicId", "PatientId", "CreatedAt" DESC);

COMMIT;
),
    CONSTRAINT "CK_ClinicalFiles_CiphertextLength" CHECK ("CiphertextByteLength" >= 0),
    CONSTRAINT "CK_ClinicalFiles_CiphertextSha256Hex" CHECK ("CiphertextSha256Hex" = '' OR "CiphertextSha256Hex" ~ '^[0-9A-Fa-f]{64}
    CONSTRAINT "CK_ClinicalFiles_State" CHECK ("State" IN ('uploading','quarantined','scanning','available','rejected','failed')),
    CONSTRAINT "CK_ClinicalFiles_Version_Positive" CHECK ("Version" >= 1)
);

-- Composite tenant-aware references prevent metadata from pointing at another
-- clinic's patient even if an application-level check is accidentally bypassed.
CREATE UNIQUE INDEX IF NOT EXISTS "IX_Patients_ClinicId_Id"
    ON "Patients" ("ClinicId", "Id");

CREATE UNIQUE INDEX IF NOT EXISTS "IX_Staff_ClinicId_Id"
    ON "Staff" ("ClinicId", "Id");

CREATE UNIQUE INDEX IF NOT EXISTS "IX_ClinicalFiles_ClinicId_Id"
    ON "ClinicalFiles" ("ClinicId", "Id");

DO $clinical_files$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'FK_ClinicalFiles_Clinics_ClinicId'
          AND conrelid = '"ClinicalFiles"'::regclass
    ) THEN
        ALTER TABLE "ClinicalFiles"
            ADD CONSTRAINT "FK_ClinicalFiles_Clinics_ClinicId"
            FOREIGN KEY ("ClinicId") REFERENCES "Clinics" ("Id")
            ON DELETE RESTRICT;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'FK_ClinicalFiles_Patients_ClinicId_PatientId'
          AND conrelid = '"ClinicalFiles"'::regclass
    ) THEN
        ALTER TABLE "ClinicalFiles"
            ADD CONSTRAINT "FK_ClinicalFiles_Patients_ClinicId_PatientId"
            FOREIGN KEY ("ClinicId", "PatientId")
            REFERENCES "Patients" ("ClinicId", "Id")
            ON DELETE RESTRICT;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'FK_ClinicalFiles_Staff_ClinicId_AuthorId'
          AND conrelid = '"ClinicalFiles"'::regclass
    ) THEN
        ALTER TABLE "ClinicalFiles"
            ADD CONSTRAINT "FK_ClinicalFiles_Staff_ClinicId_AuthorId"
            FOREIGN KEY ("ClinicId", "AuthorId")
            REFERENCES "Staff" ("ClinicId", "Id")
            ON DELETE RESTRICT;
    END IF;
END $clinical_files$;

CREATE UNIQUE INDEX IF NOT EXISTS "IX_ClinicalFiles_TenantId_OperationId"
    ON "ClinicalFiles" ("ClinicId", "OperationId");

CREATE INDEX IF NOT EXISTS "IX_ClinicalFiles_TenantId_PatientId_CreatedAt"
    ON "ClinicalFiles" ("ClinicId", "PatientId", "CreatedAt" DESC);

COMMIT;
),
    CONSTRAINT "CK_ClinicalFiles_State" CHECK ("State" IN ('uploading','quarantined','scanning','available','rejected','failed')),
    CONSTRAINT "CK_ClinicalFiles_Version_Positive" CHECK ("Version" >= 1)
);

-- Composite tenant-aware references prevent metadata from pointing at another
-- clinic's patient even if an application-level check is accidentally bypassed.
CREATE UNIQUE INDEX IF NOT EXISTS "IX_Patients_ClinicId_Id"
    ON "Patients" ("ClinicId", "Id");

CREATE UNIQUE INDEX IF NOT EXISTS "IX_Staff_ClinicId_Id"
    ON "Staff" ("ClinicId", "Id");

CREATE UNIQUE INDEX IF NOT EXISTS "IX_ClinicalFiles_ClinicId_Id"
    ON "ClinicalFiles" ("ClinicId", "Id");

DO $clinical_files$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'FK_ClinicalFiles_Clinics_ClinicId'
          AND conrelid = '"ClinicalFiles"'::regclass
    ) THEN
        ALTER TABLE "ClinicalFiles"
            ADD CONSTRAINT "FK_ClinicalFiles_Clinics_ClinicId"
            FOREIGN KEY ("ClinicId") REFERENCES "Clinics" ("Id")
            ON DELETE RESTRICT;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'FK_ClinicalFiles_Patients_ClinicId_PatientId'
          AND conrelid = '"ClinicalFiles"'::regclass
    ) THEN
        ALTER TABLE "ClinicalFiles"
            ADD CONSTRAINT "FK_ClinicalFiles_Patients_ClinicId_PatientId"
            FOREIGN KEY ("ClinicId", "PatientId")
            REFERENCES "Patients" ("ClinicId", "Id")
            ON DELETE RESTRICT;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'FK_ClinicalFiles_Staff_ClinicId_AuthorId'
          AND conrelid = '"ClinicalFiles"'::regclass
    ) THEN
        ALTER TABLE "ClinicalFiles"
            ADD CONSTRAINT "FK_ClinicalFiles_Staff_ClinicId_AuthorId"
            FOREIGN KEY ("ClinicId", "AuthorId")
            REFERENCES "Staff" ("ClinicId", "Id")
            ON DELETE RESTRICT;
    END IF;
END $clinical_files$;

CREATE UNIQUE INDEX IF NOT EXISTS "IX_ClinicalFiles_TenantId_OperationId"
    ON "ClinicalFiles" ("ClinicId", "OperationId");

CREATE INDEX IF NOT EXISTS "IX_ClinicalFiles_TenantId_PatientId_CreatedAt"
    ON "ClinicalFiles" ("ClinicId", "PatientId", "CreatedAt" DESC);

COMMIT;
