-- Upgrade existing PostgreSQL installations before deploying the API build
-- that requires CreateVisit.OperationId. Existing visits receive unique server
-- generated keys; subsequent writes must provide a client-generated UUID.
BEGIN;

ALTER TABLE "Visits"
    ADD COLUMN IF NOT EXISTS "OperationId" uuid;

UPDATE "Visits"
SET "OperationId" = gen_random_uuid()
WHERE "OperationId" IS NULL;

ALTER TABLE "Visits"
    ALTER COLUMN "OperationId" SET NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS "IX_Visits_ClinicId_OperationId"
    ON "Visits" ("ClinicId", "OperationId");

COMMIT;
