using Npgsql;

namespace Dental.Api;

/// <summary>
/// Refuses to serve traffic if the configured API login can bypass RLS, owns a protected
/// table, or if any protected relation/policy or approved SECURITY DEFINER entry point
/// has drifted. This is a startup release gate, not a substitute for penetration testing.
/// </summary>
public static class RlsStartupGuard
{
    private static readonly string[] RequiredTables =
    [
        "Clinics", "PlatformAdmins", "PlatformAuditEvents",
        "SubscriptionPlans", "ClinicSubscriptions",
        "Staff", "Patients", "Visits", "DentalChairs", "Appointments",
        "Invoices", "Payments", "Audit", "MedicalAlerts", "ToothFindings",
        "TreatmentPlanItems", "LabCases", "SyntheticPatientImages",
        "TrustedDevices", "SyncOperationReceipts", "MedicationRequests"
    ];

    private static readonly string[] ApprovedDefinerFunctions =
    [
        "dental_lookup_staff_for_login",
        "dental_lookup_platform_admin_for_login",
        "dental_platform_clinic_staff_counts",
        "dental_staff_email_exists",
        "dental_is_first_owner_provisioning",
        "dental_context_is_valid",
        "dental_rls_secret_is_configured"
    ];

    public static async Task VerifyAsync(
        string connectionString, ILogger logger, CancellationToken cancellationToken = default)
    {
        await using var connection = new NpgsqlConnection(connectionString);
        await connection.OpenAsync(cancellationToken);

        await using (var roleCommand = new NpgsqlCommand("""
            SELECT current_user,
                   r.rolsuper,
                   r.rolbypassrls,
                   r.rolcreatedb,
                   r.rolcreaterole,
                   r.rolreplication,
                   has_schema_privilege(current_user, 'public', 'CREATE'),
                   pg_has_role(current_user, 'dental_migrator', 'MEMBER'),
                   pg_has_role(current_user, 'dental_auth_definer', 'MEMBER'),
                   pg_has_role(current_user, 'pg_read_all_data', 'MEMBER'),
                   pg_has_role(current_user, 'pg_write_all_data', 'MEMBER'),
                   pg_has_role(current_user, 'pg_read_all_settings', 'MEMBER'),
                   pg_has_role(current_user, 'pg_read_all_stats', 'MEMBER'),
                   pg_has_role(current_user, 'pg_stat_scan_tables', 'MEMBER'),
                   pg_has_role(current_user, 'pg_execute_server_program', 'MEMBER'),
                   pg_has_role(current_user, 'pg_read_server_files', 'MEMBER'),
                   pg_has_role(current_user, 'pg_write_server_files', 'MEMBER'),
                   pg_has_role(current_user, 'pg_signal_backend', 'MEMBER'),
                   pg_has_role(current_user, 'pg_monitor', 'MEMBER'),
                   pg_has_role(current_user, 'pg_checkpoint', 'MEMBER'),
                   pg_has_role(current_user, 'pg_maintain', 'MEMBER'),
                   pg_has_role(current_user, 'pg_use_reserved_connections', 'MEMBER'),
                   pg_has_role(current_user, 'pg_create_subscription', 'MEMBER'),
                   pg_has_role(current_user,
                       (SELECT datdba FROM pg_database WHERE datname = current_database()),
                       'MEMBER')
            FROM pg_roles r
            WHERE r.rolname = current_user
            """, connection))
        await using (var reader = await roleCommand.ExecuteReaderAsync(cancellationToken))
        {
            if (!await reader.ReadAsync(cancellationToken))
                throw new InvalidOperationException("RLS guard could not resolve the connected PostgreSQL role.");

            var role = reader.GetString(0);
            var hasElevatedPrivilege = Enumerable.Range(1, reader.FieldCount - 1)
                .Any(index => reader.GetBoolean(index));

            if (role != "dental_app" || hasElevatedPrivilege)
            {
                throw new InvalidOperationException(
                    $"Unsafe PostgreSQL API role '{role}'. Expected dental_app without SUPERUSER, " +
                    "BYPASSRLS, CREATEDB, CREATEROLE, REPLICATION, public CREATE, database ownership, " +
                    "migrator/definer membership or privileged built-in PostgreSQL role membership.");
            }
        }

        // Audit and sync evidence is append-only for the API login. RLS limits
        // which tenant can see/insert rows; SQL privileges prevent rewriting or
        // deleting already-recorded evidence even within the caller's own clinic.
        await using (var appendOnlyCommand = new NpgsqlCommand("""
            SELECT
                has_table_privilege(current_user, 'public."Audit"', 'SELECT')
                AND has_table_privilege(current_user, 'public."Audit"', 'INSERT')
                AND NOT has_table_privilege(current_user, 'public."Audit"', 'UPDATE')
                AND NOT has_table_privilege(current_user, 'public."Audit"', 'DELETE')
                AND NOT has_table_privilege(current_user, 'public."Audit"', 'TRUNCATE')
                AND has_table_privilege(current_user, 'public."PlatformAuditEvents"', 'SELECT')
                AND has_table_privilege(current_user, 'public."PlatformAuditEvents"', 'INSERT')
                AND NOT has_table_privilege(current_user, 'public."PlatformAuditEvents"', 'UPDATE')
                AND NOT has_table_privilege(current_user, 'public."PlatformAuditEvents"', 'DELETE')
                AND NOT has_table_privilege(current_user, 'public."PlatformAuditEvents"', 'TRUNCATE')
                AND has_table_privilege(current_user, 'public."SyncOperationReceipts"', 'SELECT')
                AND has_table_privilege(current_user, 'public."SyncOperationReceipts"', 'INSERT')
                AND NOT has_table_privilege(current_user, 'public."SyncOperationReceipts"', 'UPDATE')
                AND NOT has_table_privilege(current_user, 'public."SyncOperationReceipts"', 'DELETE')
                AND NOT has_table_privilege(current_user, 'public."SyncOperationReceipts"', 'TRUNCATE')
            """, connection))
        {
            if (await appendOnlyCommand.ExecuteScalarAsync(cancellationToken) is not true)
                throw new InvalidOperationException(
                    "Unsafe append-only permissions: dental_app must not update, delete or truncate audit/sync evidence.");
        }

        var found = new HashSet<string>(StringComparer.Ordinal);
        var badTables = new List<string>();
        await using (var tableCommand = new NpgsqlCommand("""
            SELECT c.relname,
                   c.relrowsecurity,
                   c.relforcerowsecurity,
                   pg_has_role(current_user, c.relowner, 'MEMBER') AS app_is_owner,
                   (SELECT count(*) FROM pg_policy p WHERE p.polrelid = c.oid) AS policy_count,
                   EXISTS (
                       SELECT 1
                       FROM pg_policy p
                       WHERE p.polrelid = c.oid
                         AND p.polcmd = '*'
                         AND p.polpermissive
                         AND cardinality(p.polroles) = 2
                         AND 'dental_app'::regrole::oid = ANY (p.polroles)
                         AND 'dental_migrator'::regrole::oid = ANY (p.polroles)
                         AND CASE c.relname
                             WHEN 'Clinics' THEN
                                 coalesce(pg_get_expr(p.polqual, p.polrelid), '') LIKE '%dental_current_clinic_id%'
                                 AND coalesce(pg_get_expr(p.polqual, p.polrelid), '') LIKE '%dental_is_platform_admin%'
                                 AND coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '') LIKE '%dental_is_platform_admin%'
                             WHEN 'PlatformAdmins' THEN
                                 coalesce(pg_get_expr(p.polqual, p.polrelid), '') LIKE '%dental_is_platform_admin%'
                                 AND coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '') LIKE '%dental_is_platform_admin%'
                             WHEN 'PlatformAuditEvents' THEN
                                 coalesce(pg_get_expr(p.polqual, p.polrelid), '') LIKE '%dental_is_platform_admin%'
                                 AND coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '') LIKE '%dental_is_platform_admin%'
                             WHEN 'SubscriptionPlans' THEN
                                 coalesce(pg_get_expr(p.polqual, p.polrelid), '') LIKE '%dental_is_platform_admin%'
                                 AND coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '') LIKE '%dental_is_platform_admin%'
                             WHEN 'ClinicSubscriptions' THEN
                                 coalesce(pg_get_expr(p.polqual, p.polrelid), '') LIKE '%dental_is_platform_admin%'
                                 AND coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '') LIKE '%dental_is_platform_admin%'
                             WHEN 'Staff' THEN
                                 coalesce(pg_get_expr(p.polqual, p.polrelid), '') LIKE '%dental_current_clinic_id%'
                                 AND coalesce(pg_get_expr(p.polqual, p.polrelid), '') NOT LIKE '%dental_is_platform_admin%'
                                 AND coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '') LIKE '%dental_current_clinic_id%'
                                 AND coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '') LIKE '%dental_is_platform_admin%'
                                 AND coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '') LIKE '%dental_is_first_owner_provisioning%'
                                 AND coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '') LIKE '%"Role"%'
                                 AND coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '') LIKE '%owner%'
                             ELSE
                                 coalesce(pg_get_expr(p.polqual, p.polrelid), '') LIKE '%dental_current_clinic_id%'
                                 AND coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '') LIKE '%dental_current_clinic_id%'
                         END
                   ) AS has_expected_permissive_policy,
                   EXISTS (
                       SELECT 1
                       FROM pg_policy p
                       WHERE p.polrelid = c.oid
                         AND p.polcmd = '*'
                         AND NOT p.polpermissive
                         AND cardinality(p.polroles) = 1
                         AND 0::oid = ANY (p.polroles)
                         AND CASE c.relname
                             WHEN 'Clinics' THEN
                                 coalesce(pg_get_expr(p.polqual, p.polrelid), '') LIKE '%dental_current_clinic_id%'
                                 AND coalesce(pg_get_expr(p.polqual, p.polrelid), '') LIKE '%dental_is_platform_admin%'
                                 AND coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '') LIKE '%dental_is_platform_admin%'
                             WHEN 'PlatformAdmins' THEN
                                 coalesce(pg_get_expr(p.polqual, p.polrelid), '') LIKE '%dental_is_platform_admin%'
                                 AND coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '') LIKE '%dental_is_platform_admin%'
                             WHEN 'PlatformAuditEvents' THEN
                                 coalesce(pg_get_expr(p.polqual, p.polrelid), '') LIKE '%dental_is_platform_admin%'
                                 AND coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '') LIKE '%dental_is_platform_admin%'
                             WHEN 'SubscriptionPlans' THEN
                                 coalesce(pg_get_expr(p.polqual, p.polrelid), '') LIKE '%dental_is_platform_admin%'
                                 AND coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '') LIKE '%dental_is_platform_admin%'
                             WHEN 'ClinicSubscriptions' THEN
                                 coalesce(pg_get_expr(p.polqual, p.polrelid), '') LIKE '%dental_is_platform_admin%'
                                 AND coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '') LIKE '%dental_is_platform_admin%'
                             WHEN 'Staff' THEN
                                 coalesce(pg_get_expr(p.polqual, p.polrelid), '') LIKE '%dental_current_clinic_id%'
                                 AND coalesce(pg_get_expr(p.polqual, p.polrelid), '') NOT LIKE '%dental_is_platform_admin%'
                                 AND coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '') LIKE '%dental_current_clinic_id%'
                                 AND coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '') LIKE '%dental_is_platform_admin%'
                                 AND coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '') LIKE '%dental_is_first_owner_provisioning%'
                                 AND coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '') LIKE '%"Role"%'
                                 AND coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '') LIKE '%owner%'
                             ELSE
                                 coalesce(pg_get_expr(p.polqual, p.polrelid), '') LIKE '%dental_current_clinic_id%'
                                 AND coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '') LIKE '%dental_current_clinic_id%'
                         END
                   ) AS has_expected_restrictive_floor
            FROM pg_class c
            JOIN pg_namespace n ON n.oid = c.relnamespace
            WHERE n.nspname = 'public'
              AND c.relkind IN ('r', 'p')
              AND c.relname = ANY (@tables)
            """, connection))
        {
            tableCommand.Parameters.AddWithValue("tables", RequiredTables);
            await using var reader = await tableCommand.ExecuteReaderAsync(cancellationToken);
            while (await reader.ReadAsync(cancellationToken))
            {
                var name = reader.GetString(0);
                found.Add(name);
                if (!reader.GetBoolean(1) || !reader.GetBoolean(2) || reader.GetBoolean(3) ||
                    reader.GetInt64(4) != 2 || !reader.GetBoolean(5) || !reader.GetBoolean(6))
                    badTables.Add(name);
            }
        }

        var missing = RequiredTables.Except(found, StringComparer.Ordinal).ToArray();
        if (missing.Length > 0 || badTables.Count > 0)
        {
            throw new InvalidOperationException(
                "PostgreSQL RLS guard failed. Missing tables: [" + string.Join(", ", missing) +
                "]; unsafe RLS/policy/ownership tables: [" + string.Join(", ", badTables) + "].");
        }

        await using (var subscriptionForeignKeys = new NpgsqlCommand("""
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
            """, connection))
        {
            var count = Convert.ToInt32(
                await subscriptionForeignKeys.ExecuteScalarAsync(cancellationToken));
            if (count != 2)
                throw new InvalidOperationException(
                    "ClinicSubscriptions must have validated restrictive foreign keys to Clinics and SubscriptionPlans.");
        }

        await using (var medicationForeignKeys = new NpgsqlCommand("""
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
            """, connection))
        {
            var count = Convert.ToInt32(
                await medicationForeignKeys.ExecuteScalarAsync(cancellationToken));
            if (count != 3)
                throw new InvalidOperationException(
                    "MedicationRequests must have validated restrictive foreign keys to Clinics, Patients and Staff in the same clinic.");
        }

        await using (var medicationChecks = new NpgsqlCommand("""
            SELECT count(*)
            FROM pg_constraint
            WHERE conrelid = 'public."MedicationRequests"'::regclass
              AND contype = 'c'
              AND convalidated
              AND conname::text = ANY (ARRAY[
                  'CK_MedicationRequests_ClinicId',
                  'CK_MedicationRequests_Intent',
                  'CK_MedicationRequests_RequiredText',
                  'CK_MedicationRequests_Status',
                  'CK_MedicationRequests_DurationDays',
                  'CK_MedicationRequests_Quantity',
                  'CK_MedicationRequests_RefillsAllowed',
                  'CK_MedicationRequests_Priority',
                  'CK_MedicationRequests_ValidUntil',
                  'CK_MedicationRequests_SignatureState',
                  'CK_MedicationRequests_Version'
              ])
            """, connection))
        {
            var count = Convert.ToInt32(
                await medicationChecks.ExecuteScalarAsync(cancellationToken));
            if (count != 11)
                throw new InvalidOperationException(
                    "MedicationRequests is missing one or more required validated data-integrity constraints.");
        }

        await using (var medicationPermissions = new NpgsqlCommand("""
            SELECT has_table_privilege(current_user, 'public."MedicationRequests"', 'SELECT')
               AND has_table_privilege(current_user, 'public."MedicationRequests"', 'INSERT')
               AND has_column_privilege(current_user, 'public."MedicationRequests"', 'Status', 'UPDATE')
               AND has_column_privilege(current_user, 'public."MedicationRequests"', 'StatusReason', 'UPDATE')
               AND has_column_privilege(current_user, 'public."MedicationRequests"', 'SignedAt', 'UPDATE')
               AND has_column_privilege(current_user, 'public."MedicationRequests"', 'Version', 'UPDATE')
               AND has_column_privilege(current_user, 'public."MedicationRequests"', 'UpdatedAt', 'UPDATE')
               AND NOT has_column_privilege(current_user, 'public."MedicationRequests"', 'MedicationName', 'UPDATE')
               AND NOT has_table_privilege(current_user, 'public."MedicationRequests"', 'DELETE')
               AND NOT has_table_privilege(current_user, 'public."MedicationRequests"', 'TRUNCATE')
            """, connection))
        {
            var allowed = Convert.ToBoolean(
                await medicationPermissions.ExecuteScalarAsync(cancellationToken));
            if (!allowed)
                throw new InvalidOperationException(
                    "dental_app must have SELECT/INSERT and only lifecycle-column UPDATE on MedicationRequests; content UPDATE, DELETE and TRUNCATE are forbidden.");
        }

        await using (var unknownTenantTableCommand = new NpgsqlCommand("""
            SELECT string_agg(c.relname, ', ' ORDER BY c.relname)
            FROM pg_class c
            JOIN pg_namespace n ON n.oid = c.relnamespace
            WHERE n.nspname = 'public'
              AND c.relkind IN ('r', 'p')
              AND c.relname <> ALL (@known_tables)
              AND EXISTS (
                  SELECT 1 FROM pg_attribute a
                  WHERE a.attrelid = c.oid
                    AND a.attname = 'ClinicId'
                    AND a.attnum > 0
                    AND NOT a.attisdropped
              )
            """, connection))
        {
            unknownTenantTableCommand.Parameters.AddWithValue("known_tables", RequiredTables);
            var unknown = await unknownTenantTableCommand.ExecuteScalarAsync(cancellationToken) as string;
            if (!string.IsNullOrWhiteSpace(unknown))
                throw new InvalidOperationException(
                    "RLS guard found clinic-owned tables missing from the protected-table registry: " + unknown);
        }

        await using (var definerRole = new NpgsqlCommand("""
            SELECT NOT rolcanlogin AND rolbypassrls
            FROM pg_roles WHERE rolname = 'dental_auth_definer'
            """, connection))
        {
            var safe = await definerRole.ExecuteScalarAsync(cancellationToken);
            if (safe is not true)
                throw new InvalidOperationException("dental_auth_definer must be NOLOGIN and BYPASSRLS.");
        }

        await using (var secretCommand = new NpgsqlCommand("""
            SELECT NOT has_table_privilege(current_user, 'public."DentalRlsSecrets"', 'SELECT')
               AND has_table_privilege('dental_auth_definer', 'public."DentalRlsSecrets"', 'SELECT')
               AND public.dental_rls_secret_is_configured()
            """, connection))
        {
            var safe = await secretCommand.ExecuteScalarAsync(cancellationToken);
            if (safe is not true)
                throw new InvalidOperationException(
                    "RLS signing secret is missing, malformed, or readable by dental_app.");
        }

        await using (var definerCommand = new NpgsqlCommand("""
            SELECT p.proname
            FROM pg_proc p
            JOIN pg_namespace n ON n.oid = p.pronamespace
            JOIN pg_roles owner_role ON owner_role.oid = p.proowner
            WHERE n.nspname NOT IN ('pg_catalog', 'information_schema')
              AND p.prosecdef
              AND (owner_role.rolsuper OR owner_role.rolbypassrls)
              AND has_function_privilege(current_user, p.oid, 'EXECUTE')
              AND NOT (
                  n.nspname = 'public'
                  AND p.proname = ANY (@approved)
                  AND owner_role.rolname = 'dental_auth_definer'
                  AND EXISTS (
                      SELECT 1 FROM unnest(coalesce(p.proconfig, ARRAY[]::text[])) setting
                      WHERE setting LIKE 'search_path=%'
                  )
              )
            """, connection))
        {
            definerCommand.Parameters.AddWithValue("approved", ApprovedDefinerFunctions);
            await using var reader = await definerCommand.ExecuteReaderAsync(cancellationToken);
            var unexpected = new List<string>();
            while (await reader.ReadAsync(cancellationToken))
                unexpected.Add(reader.GetString(0));
            if (unexpected.Count > 0)
                throw new InvalidOperationException(
                    "RLS guard found unapproved executable SECURITY DEFINER functions: " +
                    string.Join(", ", unexpected));
        }

        await using (var approvedCommand = new NpgsqlCommand("""
            SELECT count(*)
            FROM pg_proc p
            JOIN pg_namespace n ON n.oid = p.pronamespace
            JOIN pg_roles owner_role ON owner_role.oid = p.proowner
            WHERE n.nspname = 'public'
              AND p.proname = ANY (@approved)
              AND p.prosecdef
              AND owner_role.rolname = 'dental_auth_definer'
              AND EXISTS (
                  SELECT 1 FROM unnest(coalesce(p.proconfig, ARRAY[]::text[])) setting
                  WHERE setting LIKE 'search_path=%'
              )
              AND has_function_privilege(current_user, p.oid, 'EXECUTE')
            """, connection))
        {
            approvedCommand.Parameters.AddWithValue("approved", ApprovedDefinerFunctions);
            var count = Convert.ToInt32(await approvedCommand.ExecuteScalarAsync(cancellationToken));
            if (count != ApprovedDefinerFunctions.Length)
                throw new InvalidOperationException(
                    $"RLS guard expected {ApprovedDefinerFunctions.Length} approved SECURITY DEFINER functions; found {count}.");
        }

        await using (var helperCommand = new NpgsqlCommand("""
            SELECT count(*)
            FROM pg_proc p
            JOIN pg_namespace n ON n.oid = p.pronamespace
            WHERE n.nspname = 'public'
              AND p.proname = ANY (@helpers)
              AND NOT p.prosecdef
              AND has_function_privilege(current_user, p.oid, 'EXECUTE')
            """, connection))
        {
            helperCommand.Parameters.AddWithValue("helpers",
                new[] { "dental_current_clinic_id", "dental_is_platform_admin" });
            var count = Convert.ToInt32(await helperCommand.ExecuteScalarAsync(cancellationToken));
            if (count != 2)
                throw new InvalidOperationException("RLS helper functions are missing or have unexpected security mode.");
        }

        await using (var platformContextCommand = new NpgsqlCommand(
            "SELECT pg_get_functiondef('public.dental_is_platform_admin()'::regprocedure)",
            connection))
        {
            var definition = (string?)await platformContextCommand.ExecuteScalarAsync(cancellationToken);
            if (definition is null ||
                !definition.Contains(Security.PlatformTenantId, StringComparison.Ordinal) ||
                !definition.Contains("app.clinic_id", StringComparison.Ordinal) ||
                !definition.Contains("app.actor_role", StringComparison.Ordinal) ||
                !definition.Contains("platform_admin", StringComparison.Ordinal) ||
                !definition.Contains("dental_context_is_valid", StringComparison.Ordinal))
                throw new InvalidOperationException(
                    "RLS platform-admin helper must require a valid signature, platform role and reserved platform tenant ID.");
        }

        await using (var firstOwnerCommand = new NpgsqlCommand(
            "SELECT pg_get_functiondef('public.dental_is_first_owner_provisioning(uuid)'::regprocedure)",
            connection))
        {
            var definition = (string?)await firstOwnerCommand.ExecuteScalarAsync(cancellationToken);
            if (definition is null ||
                !definition.Contains("app.provisioning_clinic_id", StringComparison.Ordinal) ||
                !definition.Contains("dental_is_platform_admin", StringComparison.Ordinal) ||
                !definition.Contains("NOT EXISTS", StringComparison.Ordinal) ||
                !definition.Contains("Staff", StringComparison.Ordinal))
                throw new InvalidOperationException(
                    "RLS first-owner helper must require a signed platform context, an explicit target clinic and no existing Staff rows.");
        }

        logger.LogInformation(
            "PostgreSQL RLS guard passed for role dental_app: {TableCount} protected relations and {DefinerCount} approved entry points.",
            RequiredTables.Length, ApprovedDefinerFunctions.Length);
    }
}
