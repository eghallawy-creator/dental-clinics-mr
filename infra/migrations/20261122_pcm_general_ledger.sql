BEGIN;

CREATE TABLE IF NOT EXISTS public."FiscalPeriods" (
    "Id" uuid PRIMARY KEY,
    "ClinicId" uuid NOT NULL,
    "Code" varchar(32) NOT NULL,
    "StartsOn" date NOT NULL,
    "EndsOn" date NOT NULL,
    "Status" varchar(16) NOT NULL DEFAULT 'open',
    "ClosedAt" timestamp with time zone NULL,
    "ClosedBy" uuid NULL,
    "Version" integer NOT NULL DEFAULT 1,
    "CreatedAt" timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "UpdatedAt" timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS public."LedgerAccounts" (
    "Id" uuid PRIMARY KEY,
    "ClinicId" uuid NOT NULL,
    "Code" varchar(24) NOT NULL,
    "Name" varchar(160) NOT NULL,
    "Description" varchar(300) NULL,
    "AccountClass" integer NOT NULL,
    "NormalBalance" varchar(8) NOT NULL,
    "PcmVersion" varchar(24) NOT NULL DEFAULT 'PCM96',
    "ParentAccountId" uuid NULL,
    "IsPostable" boolean NOT NULL DEFAULT true,
    "Active" boolean NOT NULL DEFAULT true,
    "CreatedAt" timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "UpdatedAt" timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS public."JournalEntries" (
    "Id" uuid PRIMARY KEY,
    "ClinicId" uuid NOT NULL,
    "FiscalPeriodId" uuid NOT NULL,
    "OperationId" uuid NOT NULL,
    "EntryNumber" varchar(48) NOT NULL,
    "AccountingDate" date NOT NULL,
    "Description" varchar(300) NOT NULL,
    "SourceType" varchar(40) NOT NULL DEFAULT 'manual',
    "SourceId" uuid NULL,
    "Status" varchar(16) NOT NULL DEFAULT 'draft',
    "ReversalOfId" uuid NULL,
    "CreatedBy" uuid NOT NULL,
    "PostedBy" uuid NULL,
    "PostedAt" timestamp with time zone NULL,
    "Version" integer NOT NULL DEFAULT 1,
    "CreatedAt" timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "UpdatedAt" timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS public."JournalLines" (
    "Id" uuid PRIMARY KEY,
    "ClinicId" uuid NOT NULL,
    "JournalEntryId" uuid NOT NULL,
    "AccountId" uuid NOT NULL,
    "LineNumber" integer NOT NULL,
    "Description" varchar(300) NOT NULL,
    "DebitMru" numeric(18,2) NOT NULL DEFAULT 0,
    "CreditMru" numeric(18,2) NOT NULL DEFAULT 0,
    "CreatedAt" timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE UNIQUE INDEX IF NOT EXISTS "UX_FiscalPeriods_ClinicId_Id"
    ON public."FiscalPeriods" ("ClinicId","Id");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_FiscalPeriods_ClinicId_Code"
    ON public."FiscalPeriods" ("ClinicId","Code");
CREATE INDEX IF NOT EXISTS "IX_FiscalPeriods_ClinicId_Dates"
    ON public."FiscalPeriods" ("ClinicId","StartsOn","EndsOn","Status");

CREATE UNIQUE INDEX IF NOT EXISTS "UX_LedgerAccounts_ClinicId_Id"
    ON public."LedgerAccounts" ("ClinicId","Id");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_LedgerAccounts_ClinicId_Code"
    ON public."LedgerAccounts" ("ClinicId","Code");
CREATE INDEX IF NOT EXISTS "IX_LedgerAccounts_ClinicId_ParentAccountId"
    ON public."LedgerAccounts" ("ClinicId","ParentAccountId");

CREATE UNIQUE INDEX IF NOT EXISTS "UX_JournalEntries_ClinicId_Id"
    ON public."JournalEntries" ("ClinicId","Id");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_JournalEntries_ClinicId_OperationId"
    ON public."JournalEntries" ("ClinicId","OperationId");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_JournalEntries_ClinicId_EntryNumber"
    ON public."JournalEntries" ("ClinicId","EntryNumber");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_JournalEntries_ClinicId_ReversalOfId"
    ON public."JournalEntries" ("ClinicId","ReversalOfId")
    WHERE "ReversalOfId" IS NOT NULL;
CREATE INDEX IF NOT EXISTS "IX_JournalEntries_ClinicId_Period_Date_Status"
    ON public."JournalEntries" ("ClinicId","FiscalPeriodId","AccountingDate","Status");

CREATE UNIQUE INDEX IF NOT EXISTS "UX_JournalLines_ClinicId_Id"
    ON public."JournalLines" ("ClinicId","Id");
CREATE UNIQUE INDEX IF NOT EXISTS "UX_JournalLines_ClinicId_Entry_Line"
    ON public."JournalLines" ("ClinicId","JournalEntryId","LineNumber");
CREATE INDEX IF NOT EXISTS "IX_JournalLines_ClinicId_AccountId"
    ON public."JournalLines" ("ClinicId","AccountId");

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."FiscalPeriods"'::regclass AND conname='CK_FiscalPeriods_DateRange') THEN
        ALTER TABLE public."FiscalPeriods" ADD CONSTRAINT "CK_FiscalPeriods_DateRange" CHECK ("StartsOn" <= "EndsOn");
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."FiscalPeriods"'::regclass AND conname='CK_FiscalPeriods_Status') THEN
        ALTER TABLE public."FiscalPeriods" ADD CONSTRAINT "CK_FiscalPeriods_Status" CHECK ("Status" IN ('open','closed'));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."FiscalPeriods"'::regclass AND conname='CK_FiscalPeriods_ClosedState') THEN
        ALTER TABLE public."FiscalPeriods" ADD CONSTRAINT "CK_FiscalPeriods_ClosedState"
            CHECK (("Status"='open' AND "ClosedAt" IS NULL AND "ClosedBy" IS NULL) OR
                   ("Status"='closed' AND "ClosedAt" IS NOT NULL AND "ClosedBy" IS NOT NULL));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."FiscalPeriods"'::regclass AND conname='CK_FiscalPeriods_Version') THEN
        ALTER TABLE public."FiscalPeriods" ADD CONSTRAINT "CK_FiscalPeriods_Version" CHECK ("Version" >= 1);
    END IF;

    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."LedgerAccounts"'::regclass AND conname='CK_LedgerAccounts_AccountClass') THEN
        ALTER TABLE public."LedgerAccounts" ADD CONSTRAINT "CK_LedgerAccounts_AccountClass" CHECK ("AccountClass" BETWEEN 0 AND 9);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."LedgerAccounts"'::regclass AND conname='CK_LedgerAccounts_NormalBalance') THEN
        ALTER TABLE public."LedgerAccounts" ADD CONSTRAINT "CK_LedgerAccounts_NormalBalance" CHECK ("NormalBalance" IN ('debit','credit'));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."LedgerAccounts"'::regclass AND conname='CK_LedgerAccounts_Code') THEN
        ALTER TABLE public."LedgerAccounts" ADD CONSTRAINT "CK_LedgerAccounts_Code" CHECK (char_length(btrim("Code")) BETWEEN 1 AND 24);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."LedgerAccounts"'::regclass AND conname='CK_LedgerAccounts_Name') THEN
        ALTER TABLE public."LedgerAccounts" ADD CONSTRAINT "CK_LedgerAccounts_Name" CHECK (char_length(btrim("Name")) BETWEEN 1 AND 160);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."LedgerAccounts"'::regclass AND conname='CK_LedgerAccounts_PcmVersion') THEN
        ALTER TABLE public."LedgerAccounts" ADD CONSTRAINT "CK_LedgerAccounts_PcmVersion" CHECK (char_length(btrim("PcmVersion")) BETWEEN 1 AND 24);
    END IF;

    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."JournalEntries"'::regclass AND conname='CK_JournalEntries_Status') THEN
        ALTER TABLE public."JournalEntries" ADD CONSTRAINT "CK_JournalEntries_Status" CHECK ("Status" IN ('draft','posted'));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."JournalEntries"'::regclass AND conname='CK_JournalEntries_PostedState') THEN
        ALTER TABLE public."JournalEntries" ADD CONSTRAINT "CK_JournalEntries_PostedState"
            CHECK (("Status"='draft' AND "PostedAt" IS NULL AND "PostedBy" IS NULL) OR
                   ("Status"='posted' AND "PostedAt" IS NOT NULL AND "PostedBy" IS NOT NULL));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."JournalEntries"'::regclass AND conname='CK_JournalEntries_Description') THEN
        ALTER TABLE public."JournalEntries" ADD CONSTRAINT "CK_JournalEntries_Description" CHECK (char_length(btrim("Description")) BETWEEN 1 AND 300);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."JournalEntries"'::regclass AND conname='CK_JournalEntries_EntryNumber') THEN
        ALTER TABLE public."JournalEntries" ADD CONSTRAINT "CK_JournalEntries_EntryNumber" CHECK (char_length(btrim("EntryNumber")) BETWEEN 1 AND 48);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."JournalEntries"'::regclass AND conname='CK_JournalEntries_Version') THEN
        ALTER TABLE public."JournalEntries" ADD CONSTRAINT "CK_JournalEntries_Version" CHECK ("Version" >= 1);
    END IF;

    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."JournalLines"'::regclass AND conname='CK_JournalLines_LineNumber') THEN
        ALTER TABLE public."JournalLines" ADD CONSTRAINT "CK_JournalLines_LineNumber" CHECK ("LineNumber" BETWEEN 1 AND 100);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."JournalLines"'::regclass AND conname='CK_JournalLines_Amounts') THEN
        ALTER TABLE public."JournalLines" ADD CONSTRAINT "CK_JournalLines_Amounts"
            CHECK (("DebitMru" > 0 AND "CreditMru" = 0) OR ("CreditMru" > 0 AND "DebitMru" = 0));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public."JournalLines"'::regclass AND conname='CK_JournalLines_Description') THEN
        ALTER TABLE public."JournalLines" ADD CONSTRAINT "CK_JournalLines_Description" CHECK (char_length(btrim("Description")) BETWEEN 1 AND 300);
    END IF;
END
$$;

DO $$
DECLARE item record;
BEGIN
    FOR item IN
        SELECT * FROM (VALUES
            ('FiscalPeriods','FK_FiscalPeriods_Clinics_ClinicId','FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id")'),
            ('FiscalPeriods','FK_FiscalPeriods_Staff_ClinicId_ClosedBy','FOREIGN KEY ("ClinicId","ClosedBy") REFERENCES public."Staff" ("ClinicId","Id")'),
            ('LedgerAccounts','FK_LedgerAccounts_Clinics_ClinicId','FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id")'),
            ('LedgerAccounts','FK_LedgerAccounts_LedgerAccounts_ClinicId_ParentAccountId','FOREIGN KEY ("ClinicId","ParentAccountId") REFERENCES public."LedgerAccounts" ("ClinicId","Id")'),
            ('JournalEntries','FK_JournalEntries_Clinics_ClinicId','FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id")'),
            ('JournalEntries','FK_JournalEntries_FiscalPeriods_ClinicId_FiscalPeriodId','FOREIGN KEY ("ClinicId","FiscalPeriodId") REFERENCES public."FiscalPeriods" ("ClinicId","Id")'),
            ('JournalEntries','FK_JournalEntries_Staff_ClinicId_CreatedBy','FOREIGN KEY ("ClinicId","CreatedBy") REFERENCES public."Staff" ("ClinicId","Id")'),
            ('JournalEntries','FK_JournalEntries_Staff_ClinicId_PostedBy','FOREIGN KEY ("ClinicId","PostedBy") REFERENCES public."Staff" ("ClinicId","Id")'),
            ('JournalEntries','FK_JournalEntries_JournalEntries_ClinicId_ReversalOfId','FOREIGN KEY ("ClinicId","ReversalOfId") REFERENCES public."JournalEntries" ("ClinicId","Id")'),
            ('JournalLines','FK_JournalLines_Clinics_ClinicId','FOREIGN KEY ("ClinicId") REFERENCES public."Clinics" ("Id")'),
            ('JournalLines','FK_JournalLines_JournalEntries_ClinicId_JournalEntryId','FOREIGN KEY ("ClinicId","JournalEntryId") REFERENCES public."JournalEntries" ("ClinicId","Id")'),
            ('JournalLines','FK_JournalLines_LedgerAccounts_ClinicId_AccountId','FOREIGN KEY ("ClinicId","AccountId") REFERENCES public."LedgerAccounts" ("ClinicId","Id")')
        ) AS required(table_name,constraint_name,definition)
    LOOP
        IF NOT EXISTS (
            SELECT 1 FROM pg_constraint
            WHERE conrelid=to_regclass(format('public.%I',item.table_name))
              AND conname=item.constraint_name
        ) THEN
            EXECUTE format('ALTER TABLE public.%I ADD CONSTRAINT %I %s NOT VALID',
                item.table_name,item.constraint_name,item.definition);
        END IF;
    END LOOP;
END
$$;

ALTER TABLE public."FiscalPeriods" VALIDATE CONSTRAINT "FK_FiscalPeriods_Clinics_ClinicId";
ALTER TABLE public."FiscalPeriods" VALIDATE CONSTRAINT "FK_FiscalPeriods_Staff_ClinicId_ClosedBy";
ALTER TABLE public."LedgerAccounts" VALIDATE CONSTRAINT "FK_LedgerAccounts_Clinics_ClinicId";
ALTER TABLE public."LedgerAccounts" VALIDATE CONSTRAINT "FK_LedgerAccounts_LedgerAccounts_ClinicId_ParentAccountId";
ALTER TABLE public."JournalEntries" VALIDATE CONSTRAINT "FK_JournalEntries_Clinics_ClinicId";
ALTER TABLE public."JournalEntries" VALIDATE CONSTRAINT "FK_JournalEntries_FiscalPeriods_ClinicId_FiscalPeriodId";
ALTER TABLE public."JournalEntries" VALIDATE CONSTRAINT "FK_JournalEntries_Staff_ClinicId_CreatedBy";
ALTER TABLE public."JournalEntries" VALIDATE CONSTRAINT "FK_JournalEntries_Staff_ClinicId_PostedBy";
ALTER TABLE public."JournalEntries" VALIDATE CONSTRAINT "FK_JournalEntries_JournalEntries_ClinicId_ReversalOfId";
ALTER TABLE public."JournalLines" VALIDATE CONSTRAINT "FK_JournalLines_Clinics_ClinicId";
ALTER TABLE public."JournalLines" VALIDATE CONSTRAINT "FK_JournalLines_JournalEntries_ClinicId_JournalEntryId";
ALTER TABLE public."JournalLines" VALIDATE CONSTRAINT "FK_JournalLines_LedgerAccounts_ClinicId_AccountId";

CREATE OR REPLACE FUNCTION public.dental_require_finance_role()
RETURNS void
LANGUAGE plpgsql
AS $
BEGIN
    IF coalesce(current_setting('app.actor_role',true),'') NOT IN ('owner','accountant') THEN
        RAISE EXCEPTION 'finance_role_required' USING ERRCODE='42501';
    END IF;
END
$;

CREATE OR REPLACE FUNCTION public.dental_guard_ledger_account()
RETURNS trigger
LANGUAGE plpgsql
AS $
DECLARE parent_class integer; parent_postable boolean; parent_active boolean;
BEGIN
    PERFORM public.dental_require_finance_role();
    IF TG_OP='INSERT' AND NEW."ParentAccountId" IS NOT NULL THEN
        SELECT "AccountClass","IsPostable","Active"
          INTO parent_class,parent_postable,parent_active
        FROM public."LedgerAccounts"
        WHERE "ClinicId"=NEW."ClinicId" AND "Id"=NEW."ParentAccountId";
        IF parent_class IS NULL OR parent_postable IS DISTINCT FROM false OR
           parent_active IS DISTINCT FROM true OR parent_class<>NEW."AccountClass" THEN
            RAISE EXCEPTION 'invalid_parent_ledger_account' USING ERRCODE='23514';
        END IF;
    END IF;
    IF TG_OP='UPDATE' AND OLD."Active"=true AND NEW."Active"=false AND EXISTS (
        SELECT 1 FROM public."LedgerAccounts"
        WHERE "ClinicId"=OLD."ClinicId" AND "ParentAccountId"=OLD."Id" AND "Active"=true
    ) THEN
        RAISE EXCEPTION 'ledger_account_has_active_children' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END
$;

DROP TRIGGER IF EXISTS dental_guard_ledger_account ON public."LedgerAccounts";
CREATE TRIGGER dental_guard_ledger_account
BEFORE INSERT OR UPDATE ON public."LedgerAccounts"
FOR EACH ROW EXECUTE FUNCTION public.dental_guard_ledger_account();

CREATE OR REPLACE FUNCTION public.dental_guard_journal_line()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE entry_status text; entry_reversal_of uuid; account_active boolean; account_postable boolean;
BEGIN
    PERFORM public.dental_require_finance_role();
    IF TG_OP = 'DELETE' THEN
        SELECT "Status" INTO entry_status FROM public."JournalEntries"
        WHERE "ClinicId"=OLD."ClinicId" AND "Id"=OLD."JournalEntryId";
        IF entry_status IS DISTINCT FROM 'draft' THEN
            RAISE EXCEPTION 'posted_journal_lines_are_immutable' USING ERRCODE='23514';
        END IF;
        RETURN OLD;
    END IF;

    SELECT "Status","ReversalOfId" INTO entry_status,entry_reversal_of
    FROM public."JournalEntries"
    WHERE "ClinicId"=NEW."ClinicId" AND "Id"=NEW."JournalEntryId";
    IF entry_status IS DISTINCT FROM 'draft' THEN
        RAISE EXCEPTION 'journal_lines_can_only_be_added_to_draft_entries' USING ERRCODE='23514';
    END IF;

    SELECT "Active","IsPostable" INTO account_active,account_postable
    FROM public."LedgerAccounts"
    WHERE "ClinicId"=NEW."ClinicId" AND "Id"=NEW."AccountId";
    IF account_postable IS DISTINCT FROM true OR
       (account_active IS DISTINCT FROM true AND entry_reversal_of IS NULL) THEN
        RAISE EXCEPTION 'journal_line_account_not_active_or_postable' USING ERRCODE='23514';
    END IF;

    IF TG_OP='UPDATE' THEN
        IF NEW."ClinicId"<>OLD."ClinicId" OR NEW."JournalEntryId"<>OLD."JournalEntryId" THEN
            RAISE EXCEPTION 'journal_line_parent_is_immutable' USING ERRCODE='23514';
        END IF;
    END IF;
    RETURN NEW;
END
$$;

DROP TRIGGER IF EXISTS dental_guard_journal_line ON public."JournalLines";
CREATE TRIGGER dental_guard_journal_line
BEFORE INSERT OR UPDATE OR DELETE ON public."JournalLines"
FOR EACH ROW EXECUTE FUNCTION public.dental_guard_journal_line();

CREATE OR REPLACE FUNCTION public.dental_guard_journal_entry_update()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE period_status text; period_start date; period_end date;
        line_count bigint; debit_total numeric(18,2); credit_total numeric(18,2);
        inactive_count bigint; original_status text; original_line_count bigint; mismatch_count bigint;
BEGIN
    PERFORM public.dental_require_finance_role();
    IF TG_OP='INSERT' THEN
        IF NEW."Status"<>'draft' OR NEW."PostedAt" IS NOT NULL OR NEW."PostedBy" IS NOT NULL THEN
            RAISE EXCEPTION 'journal_entry_must_be_created_as_draft' USING ERRCODE='23514';
        END IF;
        SELECT "Status","StartsOn","EndsOn" INTO period_status,period_start,period_end
        FROM public."FiscalPeriods"
        WHERE "ClinicId"=NEW."ClinicId" AND "Id"=NEW."FiscalPeriodId";
        IF period_status IS DISTINCT FROM 'open' OR
           NEW."AccountingDate"<period_start OR NEW."AccountingDate">period_end THEN
            RAISE EXCEPTION 'journal_entry_period_not_open_or_date_outside_period' USING ERRCODE='23514';
        END IF;
        RETURN NEW;
    END IF;

    IF OLD."Status"='posted' THEN
        RAISE EXCEPTION 'posted_journal_entry_is_immutable' USING ERRCODE='23514';
    END IF;
    IF NEW."Status"=OLD."Status" THEN
        RETURN NEW;
    END IF;
    IF OLD."Status"<>'draft' OR NEW."Status"<>'posted' THEN
        RAISE EXCEPTION 'invalid_journal_entry_transition' USING ERRCODE='23514';
    END IF;

    SELECT "Status","StartsOn","EndsOn" INTO period_status,period_start,period_end
    FROM public."FiscalPeriods"
    WHERE "ClinicId"=NEW."ClinicId" AND "Id"=NEW."FiscalPeriodId";
    IF period_status IS DISTINCT FROM 'open' OR
       NEW."AccountingDate"<period_start OR NEW."AccountingDate">period_end THEN
        RAISE EXCEPTION 'journal_entry_period_not_open_or_date_outside_period' USING ERRCODE='23514';
    END IF;

    SELECT count(*),coalesce(sum("DebitMru"),0),coalesce(sum("CreditMru"),0)
      INTO line_count,debit_total,credit_total
    FROM public."JournalLines"
    WHERE "ClinicId"=NEW."ClinicId" AND "JournalEntryId"=NEW."Id";
    IF line_count<2 OR debit_total<=0 OR debit_total<>credit_total THEN
        RAISE EXCEPTION 'journal_entry_not_balanced' USING ERRCODE='23514';
    END IF;

    SELECT count(*) INTO inactive_count
    FROM public."JournalLines" l
    JOIN public."LedgerAccounts" a
      ON a."ClinicId"=l."ClinicId" AND a."Id"=l."AccountId"
    WHERE l."ClinicId"=NEW."ClinicId" AND l."JournalEntryId"=NEW."Id"
      AND (NOT a."IsPostable" OR (NOT a."Active" AND NEW."ReversalOfId" IS NULL));
    IF inactive_count<>0 THEN
        RAISE EXCEPTION 'journal_entry_contains_inactive_or_non_postable_account' USING ERRCODE='23514';
    END IF;

    IF NEW."ReversalOfId" IS NOT NULL THEN
        SELECT "Status" INTO original_status
        FROM public."JournalEntries"
        WHERE "ClinicId"=NEW."ClinicId" AND "Id"=NEW."ReversalOfId";
        IF original_status IS DISTINCT FROM 'posted' THEN
            RAISE EXCEPTION 'reversal_target_must_be_posted' USING ERRCODE='23514';
        END IF;
        SELECT count(*) INTO original_line_count
        FROM public."JournalLines"
        WHERE "ClinicId"=NEW."ClinicId" AND "JournalEntryId"=NEW."ReversalOfId";
        SELECT count(*) INTO mismatch_count
        FROM public."JournalLines" reversal_line
        LEFT JOIN public."JournalLines" original_line
          ON original_line."ClinicId"=reversal_line."ClinicId"
         AND original_line."JournalEntryId"=NEW."ReversalOfId"
         AND original_line."LineNumber"=reversal_line."LineNumber"
        WHERE reversal_line."ClinicId"=NEW."ClinicId"
          AND reversal_line."JournalEntryId"=NEW."Id"
          AND (original_line."Id" IS NULL
               OR reversal_line."AccountId"<>original_line."AccountId"
               OR reversal_line."DebitMru"<>original_line."CreditMru"
               OR reversal_line."CreditMru"<>original_line."DebitMru");
        IF original_line_count<>line_count OR mismatch_count<>0 THEN
            RAISE EXCEPTION 'reversal_lines_must_exactly_offset_original' USING ERRCODE='23514';
        END IF;
    END IF;

    IF NEW."PostedAt" IS NULL OR NEW."PostedBy" IS NULL OR NEW."Version"<>OLD."Version"+1 THEN
        RAISE EXCEPTION 'journal_entry_posting_metadata_invalid' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END
$$;

DROP TRIGGER IF EXISTS dental_guard_journal_entry_update ON public."JournalEntries";
CREATE TRIGGER dental_guard_journal_entry_update
BEFORE INSERT OR UPDATE ON public."JournalEntries"
FOR EACH ROW EXECUTE FUNCTION public.dental_guard_journal_entry_update();

CREATE OR REPLACE FUNCTION public.dental_guard_fiscal_period_update()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    PERFORM public.dental_require_finance_role();
    IF TG_OP='INSERT' THEN
        IF NEW."Status"<>'open' OR NEW."ClosedAt" IS NOT NULL OR NEW."ClosedBy" IS NOT NULL THEN
            RAISE EXCEPTION 'fiscal_period_must_be_created_open' USING ERRCODE='23514';
        END IF;
        IF EXISTS (
            SELECT 1 FROM public."FiscalPeriods"
            WHERE "ClinicId"=NEW."ClinicId"
              AND daterange("StartsOn","EndsOn",'[]') && daterange(NEW."StartsOn",NEW."EndsOn",'[]')
        ) THEN
            RAISE EXCEPTION 'fiscal_period_dates_overlap' USING ERRCODE='23514';
        END IF;
        RETURN NEW;
    END IF;
    IF OLD."Status"='closed' THEN
        RAISE EXCEPTION 'closed_fiscal_period_is_immutable' USING ERRCODE='23514';
    END IF;
    IF OLD."Status"='open' AND NEW."Status"='closed' THEN
        IF EXISTS (
            SELECT 1 FROM public."JournalEntries"
            WHERE "ClinicId"=NEW."ClinicId" AND "FiscalPeriodId"=NEW."Id" AND "Status"='draft'
        ) THEN
            RAISE EXCEPTION 'fiscal_period_contains_unposted_journal_entries' USING ERRCODE='23514';
        END IF;
        IF NEW."ClosedAt" IS NULL OR NEW."ClosedBy" IS NULL OR NEW."Version"<>OLD."Version"+1 THEN
            RAISE EXCEPTION 'fiscal_period_close_metadata_invalid' USING ERRCODE='23514';
        END IF;
    END IF;
    RETURN NEW;
END
$$;

DROP TRIGGER IF EXISTS dental_guard_fiscal_period_update ON public."FiscalPeriods";
CREATE TRIGGER dental_guard_fiscal_period_update
BEFORE INSERT OR UPDATE ON public."FiscalPeriods"
FOR EACH ROW EXECUTE FUNCTION public.dental_guard_fiscal_period_update();

DO $$
DECLARE table_name text;
BEGIN
    FOREACH table_name IN ARRAY ARRAY['FiscalPeriods','LedgerAccounts','JournalEntries','JournalLines']
    LOOP
        EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY',table_name);
        EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY',table_name);
        EXECUTE format('DROP POLICY IF EXISTS clinic_isolation ON public.%I',table_name);
        EXECUTE format('DROP POLICY IF EXISTS clinic_isolation_floor ON public.%I',table_name);
        EXECUTE format(
            'CREATE POLICY clinic_isolation ON public.%I AS PERMISSIVE FOR ALL TO dental_app, dental_migrator ' ||
            'USING ("ClinicId"=(SELECT public.dental_current_clinic_id())) ' ||
            'WITH CHECK ("ClinicId"=(SELECT public.dental_current_clinic_id()))',
            table_name);
        EXECUTE format(
            'CREATE POLICY clinic_isolation_floor ON public.%I AS RESTRICTIVE FOR ALL TO PUBLIC ' ||
            'USING ("ClinicId"=(SELECT public.dental_current_clinic_id())) ' ||
            'WITH CHECK ("ClinicId"=(SELECT public.dental_current_clinic_id()))',
            table_name);
    END LOOP;
END
$$;

REVOKE ALL ON public."FiscalPeriods",public."LedgerAccounts",
    public."JournalEntries",public."JournalLines" FROM PUBLIC,dental_app;
GRANT SELECT,INSERT ON public."FiscalPeriods",public."LedgerAccounts",
    public."JournalEntries",public."JournalLines" TO dental_app;
GRANT UPDATE ("Status","ClosedAt","ClosedBy","Version","UpdatedAt")
    ON public."FiscalPeriods" TO dental_app;
GRANT UPDATE ("Name","Description","Active","UpdatedAt")
    ON public."LedgerAccounts" TO dental_app;
GRANT UPDATE ("Status","PostedAt","PostedBy","Version","UpdatedAt")
    ON public."JournalEntries" TO dental_app;

COMMIT;
