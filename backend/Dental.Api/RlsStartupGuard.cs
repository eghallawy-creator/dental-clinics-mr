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
        "TrustedDevices", "SyncOperationReceipts"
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
                   r.rolsuper
                   OR r.rolbypassrls
                   OR r.rolcreatedb
                   OR r.rolcreaterole
                   OR r.rolreplication
                   OR NOT r.rolcanlogin
                   OR r.rolinherit
                   OR has_schema_privilege(current_user, 'public', 'CREATE')
                   OR has_database_privilege(current_user, current_database(), 'CREATE')
                   OR EXISTS (
                       SELECT 1
                       FROM pg_roles candidate
                       WHERE candidate.rolname <> current_user
                         AND pg_has_role(current_user, candidate.oid, 'MEMBER')
                   )
                   OR EXISTS (
                       SELECT 1
                       FROM pg_roles member_role
                       WHERE member_role.rolname <> current_user
                         AND NOT member_role.rolsuper
                         AND pg_has_role(member_role.oid, current_user, 'MEMBER')
                   )
                   OR pg_has_role(
                       current_user,
                       (SELECT datdba FROM pg_database WHERE datname = current_database()),
                       'MEMBER') AS unsafe_role
            FROM pg_roles r
            WHERE r.rolname = current_user
            """, connection))
        await using (var reader = await roleCommand.ExecuteReaderAsync(cancellationToken))
        {
            if (!await reader.ReadAsync(cancellationToken))
                throw new InvalidOperationException("RLS guard could not resolve the connected PostgreSQL role.");

            var role = reader.GetString(0);
            if (role != "dental_app" || reader.GetBoolean(1))
            {
                throw new InvalidOperationException(
                    $"Unsafe PostgreSQL API role '{role}'. Expected dental_app with LOGIN, NOINHERIT, " +
                    "no elevated role attributes, no role memberships, no database/schema CREATE, and no database ownership.");
            }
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

        await using (var dangerousPrivilegeCommand = new NpgsqlCommand("""
            SELECT count(*)
            FROM unnest(@tables) AS protected(table_name)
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
            """, connection))
        {
            dangerousPrivilegeCommand.Parameters.AddWithValue("tables", RequiredTables);
            var unsafeCount = Convert.ToInt32(
                await dangerousPrivilegeCommand.ExecuteScalarAsync(cancellationToken));
            if (unsafeCount != 0)
                throw new InvalidOperationException(
                    "RLS privilege guard failed: dental_app must not have TRUNCATE, REFERENCES, TRIGGER or MAINTAIN on protected relations.");
        }

        await using (var appendOnlyCommand = new NpgsqlCommand("""
            SELECT count(*)
            FROM (VALUES
                ('Audit'),
                ('PlatformAuditEvents'),
                ('SyncOperationReceipts')
            ) AS append_only(table_name)
            WHERE NOT has_table_privilege(
                      current_user, format('public.%I', table_name), 'SELECT')
               OR NOT has_table_privilege(
                      current_user, format('public.%I', table_name), 'INSERT')
               OR has_table_privilege(
                      current_user, format('public.%I', table_name), 'UPDATE')
               OR has_any_column_privilege(
                      current_user, format('public.%I', table_name), 'UPDATE')
               OR has_table_privilege(
                      current_user, format('public.%I', table_name), 'DELETE')
               OR has_table_privilege(
                      current_user, format('public.%I', table_name), 'TRUNCATE')
               OR has_table_privilege(
                      current_user, format('public.%I', table_name), 'REFERENCES')
               OR has_table_privilege(
                      current_user, format('public.%I', table_name), 'TRIGGER')
               OR has_table_privilege(
                      current_user, format('public.%I', table_name), 'MAINTAIN')
            """, connection))
        {
            var unsafeCount = Convert.ToInt32(
                await appendOnlyCommand.ExecuteScalarAsync(cancellationToken));
            if (unsafeCount != 0)
                throw new InvalidOperationException(
                    "RLS append-only guard failed: dental_app must have only SELECT/INSERT on Audit, PlatformAuditEvents and SyncOperationReceipts.");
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
            SELECT NOT rolcanlogin
               AND NOT rolsuper
               AND NOT rolcreatedb
               AND NOT rolcreaterole
               AND NOT rolreplication
               AND rolbypassrls
               AND NOT rolinherit
               AND NOT has_schema_privilege('dental_auth_definer', 'public', 'CREATE')
               AND NOT has_database_privilege('dental_auth_definer', current_database(), 'CREATE')
               AND NOT EXISTS (
                   SELECT 1
                   FROM pg_roles candidate
                   WHERE candidate.rolname <> 'dental_auth_definer'
                     AND pg_has_role('dental_auth_definer', candidate.oid, 'MEMBER')
               )
                AND NOT EXISTS (
                    SELECT 1
                    FROM pg_roles member_role
                    WHERE member_role.rolname NOT IN ('dental_auth_definer', 'dental_migrator')
                      AND pg_has_role(member_role.oid, 'dental_auth_definer', 'MEMBER')
                )
            FROM pg_roles
            WHERE rolname = 'dental_auth_definer'
            """, connection))
        {
            var safe = await definerRole.ExecuteScalarAsync(cancellationToken);
            if (safe is not true)
                throw new InvalidOperationException(
                    "dental_auth_definer must be NOLOGIN, NOINHERIT, BYPASSRLS-only, and have no role memberships.");
        }

        await using (var definerAccessCommand = new NpgsqlCommand("""
            SELECT
                NOT EXISTS (
                    SELECT 1
                    FROM pg_class c
                    WHERE c.relnamespace = 'public'::regnamespace
                      AND c.relkind IN ('r', 'p', 'v', 'm', 'f', 'S')
                      AND c.relowner = 'dental_auth_definer'::regrole
                )
                AND NOT EXISTS (
                    SELECT 1
                    FROM pg_class c
                    WHERE c.relnamespace = 'public'::regnamespace
                      AND c.relkind IN ('r', 'p', 'v', 'm', 'f')
                      AND c.relname <> 'DentalRlsSecrets'
                      AND (
                          has_table_privilege('dental_auth_definer', c.oid, 'SELECT')
                          OR has_table_privilege('dental_auth_definer', c.oid, 'INSERT')
                          OR has_table_privilege('dental_auth_definer', c.oid, 'UPDATE')
                          OR has_table_privilege('dental_auth_definer', c.oid, 'DELETE')
                          OR has_table_privilege('dental_auth_definer', c.oid, 'TRUNCATE')
                          OR has_table_privilege('dental_auth_definer', c.oid, 'REFERENCES')
                          OR has_table_privilege('dental_auth_definer', c.oid, 'TRIGGER')
                          OR has_table_privilege('dental_auth_definer', c.oid, 'MAINTAIN')
                      )
                )
                AND NOT EXISTS (
                    SELECT 1
                    FROM pg_class c
                    JOIN pg_attribute a ON a.attrelid = c.oid
                    WHERE c.relnamespace = 'public'::regnamespace
                      AND c.relkind IN ('r', 'p', 'v', 'm', 'f')
                      AND c.relname <> 'DentalRlsSecrets'
                      AND a.attnum > 0
                      AND NOT a.attisdropped
                      AND (
                          has_column_privilege('dental_auth_definer', c.oid, a.attnum, 'INSERT')
                          OR has_column_privilege('dental_auth_definer', c.oid, a.attnum, 'UPDATE')
                          OR has_column_privilege('dental_auth_definer', c.oid, a.attnum, 'REFERENCES')
                          OR (
                              has_column_privilege('dental_auth_definer', c.oid, a.attnum, 'SELECT')
                              AND NOT (
                                  (c.relname = 'Staff' AND a.attname = ANY (ARRAY['Id', 'ClinicId', 'EmailNormalized', 'PasswordHash', 'Role', 'Active']))
                                  OR (c.relname = 'Clinics' AND a.attname = ANY (ARRAY['Id', 'Status']))
                                  OR (c.relname = 'PlatformAdmins' AND a.attname = ANY (ARRAY['Id', 'DisplayName', 'EmailNormalized', 'PasswordHash', 'Active']))
                              )
                          )
                      )
                )
                AND has_column_privilege('dental_auth_definer', 'public."Staff"', 'Id', 'SELECT')
                AND has_column_privilege('dental_auth_definer', 'public."Staff"', 'ClinicId', 'SELECT')
                AND has_column_privilege('dental_auth_definer', 'public."Staff"', 'EmailNormalized', 'SELECT')
                AND has_column_privilege('dental_auth_definer', 'public."Staff"', 'PasswordHash', 'SELECT')
                AND has_column_privilege('dental_auth_definer', 'public."Staff"', 'Role', 'SELECT')
                AND has_column_privilege('dental_auth_definer', 'public."Staff"', 'Active', 'SELECT')
                AND has_column_privilege('dental_auth_definer', 'public."Clinics"', 'Id', 'SELECT')
                AND has_column_privilege('dental_auth_definer', 'public."Clinics"', 'Status', 'SELECT')
                AND has_column_privilege('dental_auth_definer', 'public."PlatformAdmins"', 'Id', 'SELECT')
                AND has_column_privilege('dental_auth_definer', 'public."PlatformAdmins"', 'DisplayName', 'SELECT')
                AND has_column_privilege('dental_auth_definer', 'public."PlatformAdmins"', 'EmailNormalized', 'SELECT')
                AND has_column_privilege('dental_auth_definer', 'public."PlatformAdmins"', 'PasswordHash', 'SELECT')
                AND has_column_privilege('dental_auth_definer', 'public."PlatformAdmins"', 'Active', 'SELECT')
                AND NOT EXISTS (
                    SELECT 1
                    FROM pg_class c
                    WHERE c.relnamespace = 'public'::regnamespace
                      AND c.relkind = 'S'
                      AND (
                          has_sequence_privilege('dental_auth_definer', c.oid, 'USAGE')
                          OR has_sequence_privilege('dental_auth_definer', c.oid, 'SELECT')
                          OR has_sequence_privilege('dental_auth_definer', c.oid, 'UPDATE')
                      )
                )
            """, connection))
        {
            var safe = await definerAccessCommand.ExecuteScalarAsync(cancellationToken);
            if (safe is not true)
                throw new InvalidOperationException(
                    "dental_auth_definer has ownership or table/column/sequence privileges outside its exact login and signed-context allowlist.");
        }

        await using (var migratorRole = new NpgsqlCommand("""
            SELECT NOT r.rolsuper
               AND NOT r.rolbypassrls
               AND NOT r.rolcreatedb
               AND NOT r.rolcreaterole
               AND NOT r.rolreplication
               AND r.rolcanlogin
               AND NOT r.rolinherit
               AND NOT has_database_privilege('dental_migrator', current_database(), 'CREATE')
               AND NOT pg_has_role(
                   'dental_migrator',
                   (SELECT datdba FROM pg_database WHERE datname = current_database()),
                   'MEMBER')
               AND pg_has_role('dental_migrator', 'dental_auth_definer', 'SET')
               AND NOT pg_has_role('dental_migrator', 'dental_auth_definer', 'USAGE')
               AND NOT EXISTS (
                   SELECT 1
                   FROM pg_roles candidate
                   WHERE candidate.rolname NOT IN ('dental_migrator', 'dental_auth_definer')
                     AND pg_has_role('dental_migrator', candidate.oid, 'MEMBER')
               )
               AND NOT EXISTS (
                   SELECT 1
                   FROM pg_roles member_role
                   WHERE member_role.rolname <> 'dental_migrator'
                     AND NOT member_role.rolsuper
                     AND pg_has_role(member_role.oid, 'dental_migrator', 'MEMBER')
               )
            FROM pg_roles r
            WHERE r.rolname = 'dental_migrator'
            """, connection))
        {
            var safe = await migratorRole.ExecuteScalarAsync(cancellationToken);
            if (safe is not true)
                throw new InvalidOperationException(
                    "dental_migrator must be a NOINHERIT, non-elevated login with SET-only membership in dental_auth_definer.");
        }

        await using (var secretCommand = new NpgsqlCommand("""
            SELECT NOT has_table_privilege(current_user, 'public."DentalRlsSecrets"', 'SELECT')
               AND NOT has_any_column_privilege(current_user, 'public."DentalRlsSecrets"', 'SELECT')
               AND has_table_privilege('dental_auth_definer', 'public."DentalRlsSecrets"', 'SELECT')
               AND NOT has_table_privilege('dental_auth_definer', 'public."DentalRlsSecrets"', 'INSERT')
               AND NOT has_table_privilege('dental_auth_definer', 'public."DentalRlsSecrets"', 'UPDATE')
               AND NOT has_any_column_privilege('dental_auth_definer', 'public."DentalRlsSecrets"', 'INSERT')
               AND NOT has_any_column_privilege('dental_auth_definer', 'public."DentalRlsSecrets"', 'UPDATE')
               AND NOT has_table_privilege('dental_auth_definer', 'public."DentalRlsSecrets"', 'DELETE')
               AND NOT has_table_privilege('dental_auth_definer', 'public."DentalRlsSecrets"', 'TRUNCATE')
               AND NOT has_table_privilege('dental_auth_definer', 'public."DentalRlsSecrets"', 'REFERENCES')
               AND NOT has_any_column_privilege('dental_auth_definer', 'public."DentalRlsSecrets"', 'REFERENCES')
               AND NOT has_table_privilege('dental_auth_definer', 'public."DentalRlsSecrets"', 'TRIGGER')
               AND NOT has_table_privilege('dental_auth_definer', 'public."DentalRlsSecrets"', 'MAINTAIN')
               AND (SELECT relowner = 'dental_migrator'::regrole
                    FROM pg_class
                    WHERE oid = 'public."DentalRlsSecrets"'::regclass)
               AND NOT EXISTS (
                   SELECT 1
                   FROM pg_roles r
                   WHERE r.rolname NOT IN ('dental_migrator', 'dental_auth_definer')
                     AND NOT r.rolsuper
                     AND (
                         has_table_privilege(r.rolname, 'public."DentalRlsSecrets"', 'SELECT')
                         OR has_table_privilege(r.rolname, 'public."DentalRlsSecrets"', 'INSERT')
                         OR has_table_privilege(r.rolname, 'public."DentalRlsSecrets"', 'UPDATE')
                         OR has_table_privilege(r.rolname, 'public."DentalRlsSecrets"', 'DELETE')
                         OR has_table_privilege(r.rolname, 'public."DentalRlsSecrets"', 'TRUNCATE')
                         OR has_table_privilege(r.rolname, 'public."DentalRlsSecrets"', 'REFERENCES')
                         OR has_table_privilege(r.rolname, 'public."DentalRlsSecrets"', 'TRIGGER')
                         OR has_table_privilege(r.rolname, 'public."DentalRlsSecrets"', 'MAINTAIN')
                         OR has_any_column_privilege(r.rolname, 'public."DentalRlsSecrets"', 'SELECT')
                         OR has_any_column_privilege(r.rolname, 'public."DentalRlsSecrets"', 'INSERT')
                         OR has_any_column_privilege(r.rolname, 'public."DentalRlsSecrets"', 'UPDATE')
                         OR has_any_column_privilege(r.rolname, 'public."DentalRlsSecrets"', 'REFERENCES')
                     )
               )
               AND public.dental_rls_secret_is_configured()
            """, connection))
        {
            var safe = await secretCommand.ExecuteScalarAsync(cancellationToken);
            if (safe is not true)
                throw new InvalidOperationException(
                    "RLS signing secret is missing, not owned by dental_migrator, readable by an untrusted role, or over-privileged for dental_auth_definer.");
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
                      WHERE setting = 'search_path=pg_catalog, public, pg_temp'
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
                  WHERE setting = 'search_path=pg_catalog, public, pg_temp'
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
