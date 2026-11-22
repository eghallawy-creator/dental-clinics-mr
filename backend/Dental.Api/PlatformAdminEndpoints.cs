using System.Data;
using System.Net.Mail;
using System.Security.Claims;
using System.Text.RegularExpressions;
using Finbuckle.MultiTenant.Abstractions;
using Finbuckle.MultiTenant.EntityFrameworkCore;
using Microsoft.AspNetCore.Identity;
using Microsoft.AspNetCore.RateLimiting;
using Microsoft.EntityFrameworkCore;

namespace Dental.Api;

public sealed record PlatformLoginRequest(string Email, string Password);
public sealed record ClinicLifecycleRequest(string? Reason);
public sealed record PlatformCreateClinicRequest(string Name, string OwnerName, string OwnerEmail, string OwnerPassword);
public sealed record PlatformCreatePlanRequest(string Code, string Name, string? Description, decimal MonthlyPriceMru, int MaxUsers);
public sealed record PlatformUpdatePlanRequest(string Name, string? Description, decimal MonthlyPriceMru, int MaxUsers, bool Active);
public sealed record PlatformAssignSubscriptionRequest(Guid PlanId, string Status, DateTimeOffset? StartsAt, DateTimeOffset? TrialEndsAt, DateTimeOffset? EndsAt);
public sealed record PlatformCancelSubscriptionRequest(string? Reason);

/// <summary>
/// Platform control plane. It returns clinic metadata and aggregate counts only.
/// No patient, visit, image, diagnosis, clinical-note, invoice or payment content is exposed.
/// Subscription assignments are administrative records, not payment collection.
/// </summary>
public static class PlatformAdminEndpoints
{
    public static bool ValidReason(string? reason) =>
        !string.IsNullOrWhiteSpace(reason) &&
        reason.Trim().Length is >= 5 and <= 300;

    public static bool ValidPlanCode(string? code)
    {
        var normalized = code?.Trim();
        return normalized is { Length: >= 2 and <= 32 } &&
            Regex.IsMatch(normalized, "^[a-z][a-z0-9]*(?:-[a-z0-9]+)*$");
    }

    public static bool ValidPlan(string? name, string? description, decimal priceMru, int maxUsers) =>
        !string.IsNullOrWhiteSpace(name) && name.Trim().Length <= 120 &&
        (description?.Length ?? 0) <= 500 &&
        priceMru >= 0 && priceMru <= 100000000 && priceMru == decimal.Round(priceMru, 2) &&
        maxUsers is >= 1 and <= 500;

    public static bool TryNormalizeEmail(string? value, out string normalized)
    {
        normalized = "";
        if (string.IsNullOrWhiteSpace(value) || value.Trim().Length > 254 ||
            !MailAddress.TryCreate(value.Trim(), out var address))
            return false;

        var raw = value.Trim();
        // Reject display-name forms so the stored login identifier is exactly an email address.
        if (!string.Equals(address.Address, raw, StringComparison.OrdinalIgnoreCase))
            return false;

        normalized = address.Address.ToUpperInvariant();
        return true;
    }

    public static bool ValidClinicRequest(PlatformCreateClinicRequest input) =>
        !string.IsNullOrWhiteSpace(input.Name) && input.Name.Trim().Length <= 160 &&
        !string.IsNullOrWhiteSpace(input.OwnerName) && input.OwnerName.Trim().Length <= 160 &&
        TryNormalizeEmail(input.OwnerEmail, out _) &&
        !string.IsNullOrWhiteSpace(input.OwnerPassword) && input.OwnerPassword.Length is >= 12 and <= 256;

    public static bool ValidSubscriptionWindow(
        string? status,
        DateTimeOffset startsAt,
        DateTimeOffset? trialEndsAt,
        DateTimeOffset? endsAt,
        DateTimeOffset now)
    {
        if (status is not (SubscriptionStatuses.Trial or SubscriptionStatuses.Active) ||
            startsAt > now ||
            (endsAt.HasValue && endsAt.Value <= now) ||
            (endsAt.HasValue && endsAt.Value <= startsAt))
            return false;

        if (status == SubscriptionStatuses.Trial)
            return trialEndsAt.HasValue &&
                   trialEndsAt.Value > now &&
                   trialEndsAt.Value > startsAt &&
                   (!endsAt.HasValue || endsAt.Value >= trialEndsAt.Value);

        return trialEndsAt is null;
    }

    public static IEndpointRouteBuilder MapPlatformAdminRoutes(this IEndpointRouteBuilder endpoints)
    {
        endpoints.MapPost("platform/auth/login", async (
            PlatformLoginRequest input,
            DentalDb db,
            IPasswordHasher<PlatformAdmin> hasher,
            IConfiguration config) =>
        {
            if (string.IsNullOrWhiteSpace(input.Email) ||
                string.IsNullOrWhiteSpace(input.Password) ||
                input.Email.Length > 254)
                return Results.Unauthorized();

            var email = input.Email.Trim().ToUpperInvariant();
            var admin = await LoginLookup.FindPlatformAdminAsync(db, email);
            if (admin is null || !admin.Active ||
                hasher.VerifyHashedPassword(admin, admin.PasswordHash, input.Password) ==
                PasswordVerificationResult.Failed)
                return Results.Unauthorized();

            return Results.Ok(new
            {
                accessToken = Security.PlatformToken(admin, config),
                expiresInSeconds = 1800,
                role = Roles.PlatformAdmin,
                scope = "platform"
            });
        }).RequireRateLimiting("login");

        endpoints.MapGet("platform/overview", async (DentalDb db) =>
        {
            var totalClinics = await db.Clinics.CountAsync();
            var activeClinics = await db.Clinics.CountAsync(x => x.Status == ClinicStatuses.Active);
            var suspendedClinics = await db.Clinics.CountAsync(x => x.Status == ClinicStatuses.Suspended);
            // Aggregate only. No staff identity, email, role or user-level fields leave the database.
            var staffCounts = await PlatformStaffCounts.GetAsync(db);
            var activeStaff = staffCounts.Sum(x => x.ActiveStaffCount);
            var currentSubscriptions = await db.ClinicSubscriptions.CountAsync(x => x.IsCurrent);
            var activeSubscriptions = await db.ClinicSubscriptions.CountAsync(
                x => x.IsCurrent && x.Status == SubscriptionStatuses.Active);
            var trialSubscriptions = await db.ClinicSubscriptions.CountAsync(
                x => x.IsCurrent && x.Status == SubscriptionStatuses.Trial);
            var activePlans = await db.SubscriptionPlans.CountAsync(x => x.Active);
            return Results.Ok(new
            {
                totalClinics, activeClinics, suspendedClinics, activeStaff,
                currentSubscriptions, activeSubscriptions, trialSubscriptions, activePlans,
                currency = "MRU"
            });
        }).RequireAuthorization("platform_admin");

        endpoints.MapGet("platform/clinics", async (
            DentalDb db, string? status, int? limit) =>
        {
            var normalizedStatus = string.IsNullOrWhiteSpace(status) || status == "all"
                ? null
                : status.Trim().ToLowerInvariant();
            if (normalizedStatus is not null &&
                normalizedStatus is not (ClinicStatuses.Active or ClinicStatuses.Suspended))
                return Results.BadRequest(new { error = "invalid_clinic_status" });

            var max = Math.Clamp(limit ?? 50, 1, 100);
            var query = db.Clinics.AsNoTracking();
            if (normalizedStatus is not null)
                query = query.Where(x => x.Status == normalizedStatus);

            var clinics = await query.OrderByDescending(x => x.CreatedAt)
                .ThenBy(x => x.Id).Take(max)
                .Select(x => new
                {
                    x.Id, x.Name, x.Status, x.CreatedAt, x.MaxUsers,
                    x.SuspendedAt, x.SuspensionReason, x.Version
                }).ToListAsync();

            // This is the sole cross-clinic Staff query: a grouped count only.
            var counts = await PlatformStaffCounts.GetAsync(db);

            var clinicIds = clinics.Select(x => x.Id).ToArray();
            var currentSubscriptions = await (
                from subscription in db.ClinicSubscriptions.AsNoTracking()
                join plan in db.SubscriptionPlans.AsNoTracking() on subscription.PlanId equals plan.Id
                where subscription.IsCurrent && clinicIds.Contains(subscription.ClinicId)
                select new
                {
                    subscription.ClinicId, subscription.Id, subscription.Status,
                    subscription.MonthlyPriceMru, subscription.MaxUsers,
                    subscription.StartsAt, subscription.TrialEndsAt, subscription.EndsAt,
                    planCode = plan.Code, planName = plan.Name
                }).ToListAsync();
            var subscriptionsByClinic = currentSubscriptions.ToDictionary(x => x.ClinicId);

            var items = clinics.Select(clinic =>
            {
                var subscription = subscriptionsByClinic.GetValueOrDefault(clinic.Id);
                return new
                {
                    clinic.Id, clinic.Name, clinic.Status, clinic.CreatedAt, clinic.MaxUsers,
                    clinic.SuspendedAt, clinic.SuspensionReason, clinic.Version,
                    activeStaffCount = counts.FirstOrDefault(x =>
                        x.ClinicId == clinic.Id)?.ActiveStaffCount ?? 0,
                    subscription = subscription is null ? null : new
                    {
                        subscription.Id, subscription.Status, subscription.MonthlyPriceMru,
                        subscription.MaxUsers, subscription.StartsAt, subscription.TrialEndsAt,
                        subscription.EndsAt, subscription.planCode, subscription.planName
                    }
                };
            });
            return Results.Ok(new { items });
        }).RequireAuthorization("platform_admin");

        endpoints.MapPost("platform/clinics", CreateClinicAsync)
            .RequireAuthorization("platform_admin");

        endpoints.MapPost("platform/clinics/{id:guid}/suspend", async (
            Guid id, ClinicLifecycleRequest input, ClaimsPrincipal principal, DentalDb db) =>
            await ChangeClinicStatus(id, input, principal, db, suspend: true))
            .RequireAuthorization("platform_admin");

        endpoints.MapPost("platform/clinics/{id:guid}/reactivate", async (
            Guid id, ClinicLifecycleRequest input, ClaimsPrincipal principal, DentalDb db) =>
            await ChangeClinicStatus(id, input, principal, db, suspend: false))
            .RequireAuthorization("platform_admin");

        endpoints.MapGet("platform/plans", async (DentalDb db) =>
        {
            var items = await db.SubscriptionPlans.AsNoTracking()
                .OrderBy(x => x.MonthlyPriceMru).ThenBy(x => x.Name)
                .Select(x => new
                {
                    x.Id, x.Code, x.Name, x.Description, x.MonthlyPriceMru,
                    x.MaxUsers, x.Active, x.CreatedAt, x.UpdatedAt
                }).ToListAsync();
            return Results.Ok(new { currency = "MRU", items });
        }).RequireAuthorization("platform_admin");

        endpoints.MapPost("platform/plans", async (
            PlatformCreatePlanRequest input, ClaimsPrincipal principal, DentalDb db) =>
        {
            var code = input.Code?.Trim();
            if (!ValidPlanCode(code) ||
                !ValidPlan(input.Name, input.Description, input.MonthlyPriceMru, input.MaxUsers))
                return Results.BadRequest(new { error = "invalid_plan_input" });
            if (await db.SubscriptionPlans.AnyAsync(x => x.Code == code))
                return Results.Conflict(new { error = "plan_code_already_used" });

            var now = DateTimeOffset.UtcNow;
            var plan = new SubscriptionPlan
            {
                Code = code!, Name = input.Name.Trim(), Description = input.Description?.Trim(),
                MonthlyPriceMru = input.MonthlyPriceMru, MaxUsers = input.MaxUsers,
                Active = true, CreatedAt = now, UpdatedAt = now
            };
            db.SubscriptionPlans.Add(plan);
            db.PlatformAuditEvents.Add(NewAudit(principal, "plan.created", null,
                $"Created plan {plan.Code}; {plan.MonthlyPriceMru:0.00} MRU/month; {plan.MaxUsers} active accounts."));
            await db.SaveChangesAsync();
            return Results.Created($"/api/v1/platform/plans/{plan.Id}", new
            {
                plan.Id, plan.Code, plan.Name, plan.Description, plan.MonthlyPriceMru,
                plan.MaxUsers, plan.Active, currency = "MRU"
            });
        }).RequireAuthorization("platform_admin");

        endpoints.MapPut("platform/plans/{id:guid}", async (
            Guid id, PlatformUpdatePlanRequest input, ClaimsPrincipal principal, DentalDb db) =>
        {
            if (!ValidPlan(input.Name, input.Description, input.MonthlyPriceMru, input.MaxUsers))
                return Results.BadRequest(new { error = "invalid_plan_input" });
            var plan = await db.SubscriptionPlans.SingleOrDefaultAsync(x => x.Id == id);
            if (plan is null) return Results.NotFound();

            var previousActive = plan.Active;
            plan.Name = input.Name.Trim();
            plan.Description = input.Description?.Trim();
            plan.MonthlyPriceMru = input.MonthlyPriceMru;
            plan.MaxUsers = input.MaxUsers;
            plan.Active = input.Active;
            plan.UpdatedAt = DateTimeOffset.UtcNow;
            db.PlatformAuditEvents.Add(NewAudit(principal, "plan.updated", null,
                $"Updated plan {plan.Code}; active {previousActive}->{plan.Active}; new price {plan.MonthlyPriceMru:0.00} MRU/month; {plan.MaxUsers} accounts for new assignments."));
            await db.SaveChangesAsync();
            return Results.Ok(new
            {
                plan.Id, plan.Code, plan.Name, plan.Description, plan.MonthlyPriceMru,
                plan.MaxUsers, plan.Active, plan.UpdatedAt, currency = "MRU"
            });
        }).RequireAuthorization("platform_admin");

        endpoints.MapGet("platform/subscriptions", async (DentalDb db, string? status, int? limit) =>
        {
            var allowed = new[]
            {
                SubscriptionStatuses.Trial, SubscriptionStatuses.Active, SubscriptionStatuses.PastDue,
                SubscriptionStatuses.Cancelled, SubscriptionStatuses.Expired, SubscriptionStatuses.Replaced
            };
            if (status is not null && !allowed.Contains(status))
                return Results.BadRequest(new { error = "invalid_subscription_status" });
            var max = Math.Clamp(limit ?? 100, 1, 200);
            var query =
                from subscription in db.ClinicSubscriptions.AsNoTracking()
                join clinic in db.Clinics.AsNoTracking() on subscription.ClinicId equals clinic.Id
                join plan in db.SubscriptionPlans.AsNoTracking() on subscription.PlanId equals plan.Id
                select new
                {
                    subscription.Id, subscription.ClinicId, clinicName = clinic.Name,
                    clinicStatus = clinic.Status, subscription.PlanId, planCode = plan.Code,
                    planName = plan.Name, subscription.Status, subscription.MonthlyPriceMru,
                    subscription.MaxUsers, subscription.StartsAt, subscription.TrialEndsAt,
                    subscription.EndsAt, subscription.IsCurrent, subscription.CreatedAt,
                    subscription.UpdatedAt
                };
            if (status is not null) query = query.Where(x => x.Status == status);
            var items = await query.OrderByDescending(x => x.IsCurrent)
                .ThenByDescending(x => x.UpdatedAt).Take(max).ToListAsync();
            return Results.Ok(new { currency = "MRU", items });
        }).RequireAuthorization("platform_admin");

        endpoints.MapPut("platform/clinics/{id:guid}/subscription", async (
            Guid id, PlatformAssignSubscriptionRequest input, ClaimsPrincipal principal, DentalDb db) =>
        {
            var now = DateTimeOffset.UtcNow;
            var startsAt = input.StartsAt ?? now;
            if (!ValidSubscriptionWindow(input.Status, startsAt, input.TrialEndsAt, input.EndsAt, now))
                return Results.BadRequest(new { error = "invalid_subscription_window" });

            var clinic = await db.Clinics.SingleOrDefaultAsync(x => x.Id == id);
            if (clinic is null) return Results.NotFound();
            if (clinic.Status != ClinicStatuses.Active)
                return Results.Conflict(new { error = "cannot_assign_subscription_to_suspended_clinic" });
            var plan = await db.SubscriptionPlans.SingleOrDefaultAsync(x => x.Id == input.PlanId && x.Active);
            if (plan is null) return Results.BadRequest(new { error = "active_plan_not_found" });

            var previous = await db.ClinicSubscriptions.SingleOrDefaultAsync(x => x.ClinicId == id && x.IsCurrent);
            // PUT retries must not replace the same assignment or create duplicate
            // subscription-history/audit rows after a lost HTTP response.
            if (previous is not null && previous.PlanId == plan.Id && previous.Status == input.Status &&
                (!input.StartsAt.HasValue || previous.StartsAt == input.StartsAt.Value) &&
                previous.TrialEndsAt == input.TrialEndsAt && previous.EndsAt == input.EndsAt &&
                previous.MonthlyPriceMru == plan.MonthlyPriceMru && previous.MaxUsers == plan.MaxUsers)
                return Results.Ok(new { previous.Id, previous.ClinicId, previous.PlanId, previous.Status,
                    previous.MonthlyPriceMru, previous.MaxUsers, previous.StartsAt, previous.TrialEndsAt,
                    previous.EndsAt, previous.IsCurrent, currency = "MRU", repeated = true });

            if (previous is not null)
            {
                previous.IsCurrent = false;
                previous.Status = SubscriptionStatuses.Replaced;
                previous.EndsAt = now;
                previous.UpdatedAt = now;
            }
            var subscription = new ClinicSubscription
            {
                ClinicId = id, PlanId = plan.Id, Status = input.Status,
                MonthlyPriceMru = plan.MonthlyPriceMru, MaxUsers = plan.MaxUsers,
                StartsAt = startsAt,
                TrialEndsAt = input.Status == SubscriptionStatuses.Trial ? input.TrialEndsAt : null,
                EndsAt = input.EndsAt, IsCurrent = true, CreatedAt = now, UpdatedAt = now
            };
            clinic.MaxUsers = plan.MaxUsers;
            clinic.Version++;
            db.ClinicSubscriptions.Add(subscription);
            db.PlatformAuditEvents.Add(NewAudit(principal, "subscription.assigned", id,
                $"Assigned {plan.Code}; {subscription.Status}; {plan.MonthlyPriceMru:0.00} MRU/month; max {plan.MaxUsers} accounts."));
            await db.SaveChangesAsync();
            return Results.Created($"/api/v1/platform/subscriptions/{subscription.Id}", new
            {
                subscription.Id, subscription.ClinicId, subscription.PlanId, subscription.Status,
                subscription.MonthlyPriceMru, subscription.MaxUsers, subscription.StartsAt,
                subscription.TrialEndsAt, subscription.EndsAt, subscription.IsCurrent,
                currency = "MRU"
            });
        }).RequireAuthorization("platform_admin")
          .WithMetadata(new TenantTransactionMetadata(IsolationLevel.Serializable));

        endpoints.MapPost("platform/subscriptions/{id:guid}/cancel", async (
            Guid id, PlatformCancelSubscriptionRequest input, ClaimsPrincipal principal, DentalDb db) =>
        {
            if (!ValidReason(input.Reason))
                return Results.BadRequest(new { error = "invalid_reason", minimumLength = 5, maximumLength = 300 });
            var subscription = await db.ClinicSubscriptions.SingleOrDefaultAsync(x => x.Id == id && x.IsCurrent);
            if (subscription is null) return Results.NotFound();
            var clinic = await db.Clinics.SingleOrDefaultAsync(x => x.Id == subscription.ClinicId);
            if (clinic is null) return Results.NotFound();

            var now = DateTimeOffset.UtcNow;
            subscription.Status = SubscriptionStatuses.Cancelled;
            subscription.IsCurrent = false;
            subscription.EndsAt = now;
            subscription.UpdatedAt = now;
            // Cancellation does not delete or deactivate existing staff; it prevents adding seats beyond the owner-only fallback.
            clinic.MaxUsers = 1;
            clinic.Version++;
            db.PlatformAuditEvents.Add(NewAudit(principal, "subscription.cancelled", clinic.Id, input.Reason!.Trim()));
            await db.SaveChangesAsync();
            return Results.Ok(new { subscription.Id, subscription.Status, subscription.EndsAt, clinic.MaxUsers });
        }).RequireAuthorization("platform_admin")
          .WithMetadata(new TenantTransactionMetadata(IsolationLevel.Serializable));

        endpoints.MapGet("platform/audit", async (DentalDb db, int? limit) =>
        {
            var max = Math.Clamp(limit ?? 50, 1, 100);
            var events = await db.PlatformAuditEvents.AsNoTracking()
                .OrderByDescending(x => x.Timestamp).ThenByDescending(x => x.Id)
                .Take(max)
                .Select(x => new
                {
                    x.Id, x.ActorId, x.ClinicId, x.Action, x.Reason, x.Timestamp
                }).ToListAsync();
            return Results.Ok(new { items = events });
        }).RequireAuthorization("platform_admin");

        return endpoints;
    }

    private static async Task<IResult> CreateClinicAsync(
        PlatformCreateClinicRequest input,
        ClaimsPrincipal principal,
        DbContextOptions<DentalDb> options,
        IPasswordHasher<StaffUser> staffHasher,
        IConfiguration config,
        CancellationToken ct)
    {
        if (!ValidClinicRequest(input))
            return Results.BadRequest(new { error = "invalid_clinic_or_owner_input" });

        var clinicId = Guid.NewGuid();
        var tenantId = clinicId.ToString("D");
        var tenant = new TenantInfo { Id = tenantId, Identifier = tenantId, Name = "Clinic provisioning" };
        await using var db = MultiTenantDbContext.Create<DentalDb, TenantInfo>(tenant, options);
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);

        // This separate provisioning DbContext must establish its own transaction-local
        // platform context; the request filter's connection/transaction is not shared.
        var platformTenantId = Guid.Parse(Security.PlatformTenantId);
        var platformSignature = RlsTenantContext.CreateSignature(platformTenantId, Roles.PlatformAdmin, config);
        await db.Database.ExecuteSqlInterpolatedAsync(
            $"SELECT set_config('app.clinic_id', {platformTenantId.ToString("D")}, true)", ct);
        await db.Database.ExecuteSqlInterpolatedAsync(
            $"SELECT set_config('app.actor_role', {Roles.PlatformAdmin}, true)", ct);
        await db.Database.ExecuteSqlInterpolatedAsync(
            $"SELECT set_config('app.clinic_signature', {platformSignature}, true)", ct);

        var actorId = Security.Actor(principal);
        // Revalidate the operator in the provisioning transaction: this DbContext is
        // deliberately separate from the request filter's transaction.
        if (!await db.PlatformAdmins.AsNoTracking()
                .AnyAsync(x => x.Id == actorId && x.Active, ct))
            return Results.Unauthorized();

        if (!TryNormalizeEmail(input.OwnerEmail, out var email))
            return Results.BadRequest(new { error = "invalid_clinic_or_owner_input" });
        if (await LoginLookup.StaffEmailExistsAsync(db, email, ct) ||
            await db.PlatformAdmins.AnyAsync(x => x.EmailNormalized == email, ct))
            return Results.Conflict(new { error = "email_already_used" });

        var now = DateTimeOffset.UtcNow;
        var clinic = new Clinic
        {
            Id = clinicId, Name = input.Name.Trim(), MaxUsers = 1,
            Status = ClinicStatuses.Active, CreatedAt = now, Version = 1
        };
        var owner = new StaffUser
        {
            ClinicId = clinicId, Name = input.OwnerName.Trim(),
            EmailNormalized = email, Role = Roles.Owner, Active = true
        };
        owner.PasswordHash = staffHasher.HashPassword(owner, input.OwnerPassword);

        // Persist the clinic row first so the SQL foreign key is satisfied even
        // though Staff's ClinicId relationship is enforced by the database migration.
        db.Clinics.Add(clinic);
        await db.SaveChangesAsync(ct);

        // The database permits the platform context to insert only the first
        // owner for this target clinic; the provisioning target is transaction-local.
        await db.Database.ExecuteSqlInterpolatedAsync(
            $"SELECT set_config('app.provisioning_clinic_id', {clinicId.ToString("D")}, true)", ct);

        db.Staff.Add(owner);
        db.PlatformAuditEvents.Add(new PlatformAuditEvent
        {
            ActorId = actorId, ClinicId = clinicId,
            Action = "clinic.created", Reason = $"Clinic created; owner account {owner.Id} provisioned.",
            Timestamp = now
        });
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
        return Results.Created($"/api/v1/platform/clinics/{clinic.Id}", new
        {
            clinic.Id, clinic.Name, clinic.Status, clinic.MaxUsers,
            ownerUserId = owner.Id, ownerEmail = email
        });
    }

    private static async Task<IResult> ChangeClinicStatus(
        Guid id, ClinicLifecycleRequest input, ClaimsPrincipal principal,
        DentalDb db, bool suspend)
    {
        if (!ValidReason(input.Reason))
            return Results.BadRequest(new { error = "invalid_reason", minimumLength = 5, maximumLength = 300 });

        var clinic = await db.Clinics.SingleOrDefaultAsync(x => x.Id == id);
        if (clinic is null)
            return Results.NotFound();

        var expected = suspend ? ClinicStatuses.Active : ClinicStatuses.Suspended;
        if (!string.Equals(clinic.Status, expected, StringComparison.Ordinal))
            return Results.Conflict(new
            {
                error = "invalid_clinic_state",
                clinicStatus = clinic.Status
            });

        var now = DateTimeOffset.UtcNow;
        clinic.Status = suspend ? ClinicStatuses.Suspended : ClinicStatuses.Active;
        clinic.SuspendedAt = suspend ? now : null;
        clinic.SuspensionReason = suspend ? input.Reason!.Trim() : null;
        clinic.Version++;

        db.PlatformAuditEvents.Add(new PlatformAuditEvent
        {
            ActorId = Security.Actor(principal),
            ClinicId = clinic.Id,
            Action = suspend ? "clinic.suspended" : "clinic.reactivated",
            Reason = input.Reason!.Trim(),
            Timestamp = now
        });

        try
        {
            await db.SaveChangesAsync();
        }
        catch (DbUpdateConcurrencyException)
        {
            return Results.Conflict(new { error = "concurrent_clinic_lifecycle_change" });
        }

        return Results.Ok(new { clinicId = clinic.Id, status = clinic.Status, clinic.Version });
    }

    private static PlatformAuditEvent NewAudit(ClaimsPrincipal principal, string action, Guid? clinicId, string reason) =>
        new()
        {
            ActorId = Security.Actor(principal), ClinicId = clinicId,
            Action = action, Reason = reason, Timestamp = DateTimeOffset.UtcNow
        };
}
