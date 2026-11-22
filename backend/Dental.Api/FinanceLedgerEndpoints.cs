using System.Data;
using System.Security.Claims;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Routing;
using Microsoft.EntityFrameworkCore;

namespace Dental.Api;

public static class FinanceLedgerEndpoints
{
    public static IEndpointRouteBuilder MapFinanceLedger(this IEndpointRouteBuilder routes)
    {
        routes.MapGet("/finance/accounts", async (ClaimsPrincipal user, DentalDb db) =>
        {
            var tenant = Security.Clinic(user).ToString("D");
            var accounts = await db.LedgerAccounts.AsNoTracking()
                .Where(x => x.TenantId == tenant)
                .OrderBy(x => x.Code).Take(500)
                .Select(x => new {
                    x.Id, x.Code, x.Name, x.Description, x.AccountClass,
                    x.NormalBalance, x.PcmVersion, x.ParentAccountId,
                    x.IsPostable, x.Active, x.CreatedAt, x.UpdatedAt
                }).ToListAsync();
            return Results.Ok(accounts);
        }).RequireAuthorization("finance");

        routes.MapGet("/finance/accounts/{id:guid}", async (
            Guid id, ClaimsPrincipal user, DentalDb db) =>
        {
            var tenant = Security.Clinic(user).ToString("D");
            var account = await db.LedgerAccounts.AsNoTracking()
                .Where(x => x.TenantId == tenant && x.Id == id)
                .Select(x => new { x.Id, x.Code, x.Name, x.Description, x.AccountClass,
                    x.NormalBalance, x.PcmVersion, x.ParentAccountId, x.IsPostable,
                    x.Active, x.CreatedAt, x.UpdatedAt })
                .SingleOrDefaultAsync();
            return account is null ? Results.NotFound() : Results.Ok(account);
        }).RequireAuthorization("finance");

        routes.MapPost("/finance/accounts", async (
            CreateLedgerAccount input, ClaimsPrincipal user, DentalDb db) =>
        {
            if (!FinanceLedgerRules.ValidAccount(input))
                return Results.BadRequest(new { error = "invalid_ledger_account" });

            var tenant = Security.Clinic(user).ToString("D");
            var code = input.Code.Trim().ToUpperInvariant();
            if (await db.LedgerAccounts.AnyAsync(x => x.TenantId == tenant && x.Code == code))
                return Results.Conflict(new { error = "account_code_already_exists" });

            if (input.ParentAccountId is { } parentId)
            {
                var parent = await db.LedgerAccounts.AsNoTracking()
                    .SingleOrDefaultAsync(x => x.TenantId == tenant && x.Id == parentId);
                if (parent is null) return Results.NotFound(new { error = "parent_account_not_found" });
                if (parent.IsPostable || parent.AccountClass != input.AccountClass)
                    return Results.Conflict(new { error = "invalid_parent_account" });
            }

            var account = new LedgerAccount
            {
                ClinicId = Security.Clinic(user),
                Code = code,
                Name = input.Name.Trim(),
                Description = string.IsNullOrWhiteSpace(input.Description) ? null : input.Description.Trim(),
                AccountClass = input.AccountClass,
                NormalBalance = input.NormalBalance,
                PcmVersion = input.PcmVersion.Trim().ToUpperInvariant(),
                ParentAccountId = input.ParentAccountId,
                IsPostable = input.IsPostable,
                Active = true
            };
            db.LedgerAccounts.Add(account);
            Security.Audit(db, user, "ledger.account.created", "ledger_account", account.Id);
            try { await db.SaveChangesAsync(); }
            catch (DbUpdateException) { return Results.Conflict(new { error = "account_code_or_parent_conflict" }); }

            return Results.Created("/api/v1/finance/accounts/" + account.Id,
                new { account.Id, account.Code, account.Name, account.AccountClass, account.PcmVersion });
        }).RequireAuthorization("finance");

        routes.MapPatch("/finance/accounts/{id:guid}/active", async (
            Guid id, SetLedgerAccountActive input, ClaimsPrincipal user, DentalDb db) =>
        {
            var tenant = Security.Clinic(user).ToString("D");
            var account = await db.LedgerAccounts.SingleOrDefaultAsync(x => x.TenantId == tenant && x.Id == id);
            if (account is null) return Results.NotFound();
            if (!input.Active && await db.LedgerAccounts.AnyAsync(x =>
                x.TenantId == tenant && x.ParentAccountId == id && x.Active))
                return Results.Conflict(new { error = "account_has_active_children" });

            account.Active = input.Active;
            account.UpdatedAt = DateTimeOffset.UtcNow;
            Security.Audit(db, user, input.Active ? "ledger.account.activated" : "ledger.account.deactivated",
                "ledger_account", id);
            await db.SaveChangesAsync();
            return Results.Ok(new { account.Id, account.Active, account.UpdatedAt });
        }).RequireAuthorization("finance");

        routes.MapGet("/finance/periods", async (ClaimsPrincipal user, DentalDb db) =>
        {
            var tenant = Security.Clinic(user).ToString("D");
            return Results.Ok(await db.FiscalPeriods.AsNoTracking()
                .Where(x => x.TenantId == tenant)
                .OrderByDescending(x => x.StartsOn)
                .Select(x => new { x.Id, x.Code, x.StartsOn, x.EndsOn, x.Status, x.ClosedAt, x.Version })
                .Take(100).ToListAsync());
        }).RequireAuthorization("finance");

        routes.MapGet("/finance/periods/{id:guid}", async (
            Guid id, ClaimsPrincipal user, DentalDb db) =>
        {
            var tenant = Security.Clinic(user).ToString("D");
            var period = await db.FiscalPeriods.AsNoTracking()
                .Where(x => x.TenantId == tenant && x.Id == id)
                .Select(x => new { x.Id, x.Code, x.StartsOn, x.EndsOn, x.Status,
                    x.ClosedAt, x.ClosedBy, x.Version, x.CreatedAt, x.UpdatedAt })
                .SingleOrDefaultAsync();
            return period is null ? Results.NotFound() : Results.Ok(period);
        }).RequireAuthorization("finance");

        routes.MapPost("/finance/periods", async (
            CreateFiscalPeriod input, ClaimsPrincipal user, DentalDb db) =>
        {
            if (!FinanceLedgerRules.ValidPeriod(input))
                return Results.BadRequest(new { error = "invalid_fiscal_period" });

            var tenant = Security.Clinic(user).ToString("D");
            var code = input.Code.Trim().ToUpperInvariant();
            var duplicate = await db.FiscalPeriods.AnyAsync(x => x.TenantId == tenant &&
                (x.Code == code || (input.StartsOn <= x.EndsOn && input.EndsOn >= x.StartsOn)));
            if (duplicate) return Results.Conflict(new { error = "fiscal_period_overlap_or_duplicate" });

            var period = new FiscalPeriod
            {
                ClinicId = Security.Clinic(user), Code = code,
                StartsOn = input.StartsOn, EndsOn = input.EndsOn
            };
            db.FiscalPeriods.Add(period);
            Security.Audit(db, user, "ledger.fiscal_period.created", "fiscal_period", period.Id);
            try { await db.SaveChangesAsync(); }
            catch (DbUpdateException) { return Results.Conflict(new { error = "fiscal_period_conflict" }); }
            return Results.Created("/api/v1/finance/periods/" + period.Id,
                new { period.Id, period.Code, period.StartsOn, period.EndsOn, period.Status });
        }).RequireAuthorization("finance")
          .WithMetadata(new TenantTransactionMetadata(IsolationLevel.Serializable));

        routes.MapPost("/finance/periods/{id:guid}/close", async (
            Guid id, ClaimsPrincipal user, DentalDb db) =>
        {
            var tenant = Security.Clinic(user).ToString("D");
            var period = await db.FiscalPeriods.SingleOrDefaultAsync(x => x.TenantId == tenant && x.Id == id);
            if (period is null) return Results.NotFound();
            if (period.Status == "closed")
                return Results.Ok(new { period.Id, period.Status, period.ClosedAt, repeated = true });
            if (await db.JournalEntries.AnyAsync(x =>
                x.TenantId == tenant && x.FiscalPeriodId == id && x.Status == "draft"))
                return Results.Conflict(new { error = "fiscal_period_has_draft_entries" });

            period.Status = "closed";
            period.ClosedAt = DateTimeOffset.UtcNow;
            period.ClosedBy = Security.Actor(user);
            period.Version++;
            period.UpdatedAt = DateTimeOffset.UtcNow;
            Security.Audit(db, user, "ledger.fiscal_period.closed", "fiscal_period", id);
            try { await db.SaveChangesAsync(); }
            catch (DbUpdateException) { return Results.Conflict(new { error = "fiscal_period_close_rejected" }); }
            return Results.Ok(new { period.Id, period.Status, period.ClosedAt, period.Version, repeated = false });
        }).RequireAuthorization("finance")
          .WithMetadata(new TenantTransactionMetadata(IsolationLevel.Serializable));

        routes.MapPost("/finance/journal-entries", async (
            CreateJournalEntry input, ClaimsPrincipal user, DentalDb db) =>
        {
            if (!FinanceLedgerRules.ValidJournal(input))
                return Results.BadRequest(new { error = "invalid_or_unbalanced_journal" });

            var tenant = Security.Clinic(user).ToString("D");
            var inputLines = input.Lines!;
            var description = input.Description.Trim();
            var sourceType = string.IsNullOrWhiteSpace(input.SourceType) ? "manual" : input.SourceType.Trim().ToLowerInvariant();

            var previous = await db.JournalEntries.AsNoTracking()
                .SingleOrDefaultAsync(x => x.TenantId == tenant && x.OperationId == input.OperationId);
            if (previous is not null)
            {
                var previousLines = await db.JournalLines.AsNoTracking()
                    .Where(x => x.TenantId == tenant && x.JournalEntryId == previous.Id)
                    .OrderBy(x => x.LineNumber).ToListAsync();
                if (!FinanceLedgerRules.Matches(previous,
                    input with { Description = description, SourceType = sourceType }, previousLines))
                    return Results.Conflict(new { error = "operation_payload_mismatch" });
                return Results.Ok(new { previous.Id, previous.EntryNumber, previous.Status, previous.Version, repeated = true });
            }

            var period = await db.FiscalPeriods.AsNoTracking()
                .SingleOrDefaultAsync(x => x.TenantId == tenant && x.Id == input.FiscalPeriodId);
            if (period is null) return Results.NotFound(new { error = "fiscal_period_not_found" });
            if (period.Status != "open" || input.AccountingDate < period.StartsOn || input.AccountingDate > period.EndsOn)
                return Results.Conflict(new { error = "fiscal_period_not_open_or_date_outside_period" });

            var accountIds = inputLines.Select(x => x.AccountId).Distinct().ToArray();
            var activeAccounts = await db.LedgerAccounts.AsNoTracking()
                .Where(x => x.TenantId == tenant && accountIds.Contains(x.Id) && x.Active && x.IsPostable)
                .Select(x => x.Id).ToListAsync();
            if (activeAccounts.Count != accountIds.Length)
                return Results.Conflict(new { error = "journal_contains_unknown_inactive_or_non_postable_account" });

            var entry = new JournalEntry
            {
                ClinicId = Security.Clinic(user),
                FiscalPeriodId = input.FiscalPeriodId,
                OperationId = input.OperationId,
                EntryNumber = "JRN-" + Guid.NewGuid().ToString("N").ToUpperInvariant(),
                AccountingDate = input.AccountingDate,
                Description = description,
                SourceType = sourceType,
                SourceId = input.SourceId,
                CreatedBy = Security.Actor(user)
            };
            db.JournalEntries.Add(entry);
            try
            {
                // Insert the draft parent first; SQL triggers on JournalLines require it to exist.
                await db.SaveChangesAsync();
                for (var i = 0; i < inputLines.Count; i++)
                {
                    var line = inputLines[i];
                    db.JournalLines.Add(new JournalLine
                    {
                        ClinicId = Security.Clinic(user),
                        JournalEntryId = entry.Id,
                        AccountId = line.AccountId,
                        LineNumber = i + 1,
                        Description = line.Description.Trim(),
                        DebitMru = line.DebitMru,
                        CreditMru = line.CreditMru
                    });
                }
                Security.Audit(db, user, "ledger.journal_entry.created", "journal_entry", entry.Id);
                await db.SaveChangesAsync();
            }
            catch (DbUpdateException) { return Results.Conflict(new { error = "journal_entry_conflict" }); }
            return Results.Created("/api/v1/finance/journal-entries/" + entry.Id,
                new { entry.Id, entry.EntryNumber, entry.Status, entry.Version, repeated = false });
        }).RequireAuthorization("finance")
          .WithMetadata(new TenantTransactionMetadata(IsolationLevel.Serializable));

        routes.MapPost("/finance/journal-entries/{id:guid}/post", async (
            Guid id, ClaimsPrincipal user, DentalDb db) =>
        {
            var tenant = Security.Clinic(user).ToString("D");
            var entry = await db.JournalEntries.SingleOrDefaultAsync(x => x.TenantId == tenant && x.Id == id);
            if (entry is null) return Results.NotFound();
            if (entry.Status == "posted")
                return Results.Ok(new { entry.Id, entry.EntryNumber, entry.Status, entry.PostedAt, repeated = true });
            if (entry.Status != "draft") return Results.Conflict(new { error = "journal_entry_not_draft" });

            var period = await db.FiscalPeriods.AsNoTracking()
                .SingleOrDefaultAsync(x => x.TenantId == tenant && x.Id == entry.FiscalPeriodId);
            if (period is null || period.Status != "open" ||
                entry.AccountingDate < period.StartsOn || entry.AccountingDate > period.EndsOn)
                return Results.Conflict(new { error = "fiscal_period_not_open_or_date_outside_period" });

            var lines = await db.JournalLines.AsNoTracking()
                .Where(x => x.TenantId == tenant && x.JournalEntryId == id)
                .OrderBy(x => x.LineNumber).ToListAsync();
            if (!FinanceLedgerRules.Balanced(lines))
                return Results.Conflict(new { error = "journal_entry_not_balanced" });

            var accountIds = lines.Select(x => x.AccountId).Distinct().ToArray();
            var activeCount = await db.LedgerAccounts.CountAsync(x =>
                x.TenantId == tenant && accountIds.Contains(x.Id) && x.Active && x.IsPostable);
            if (activeCount != accountIds.Length)
                return Results.Conflict(new { error = "journal_contains_inactive_or_non_postable_account" });

            entry.Status = "posted";
            entry.PostedAt = DateTimeOffset.UtcNow;
            entry.PostedBy = Security.Actor(user);
            entry.Version++;
            entry.UpdatedAt = DateTimeOffset.UtcNow;
            Security.Audit(db, user, "ledger.journal_entry.posted", "journal_entry", id);
            try { await db.SaveChangesAsync(); }
            catch (DbUpdateException) { return Results.Conflict(new { error = "journal_posting_rejected" }); }
            return Results.Ok(new { entry.Id, entry.EntryNumber, entry.Status, entry.PostedAt, entry.Version, repeated = false });
        }).RequireAuthorization("finance")
          .WithMetadata(new TenantTransactionMetadata(IsolationLevel.Serializable));

        routes.MapPost("/finance/journal-entries/{id:guid}/reverse", async (
            Guid id, ReverseJournalEntry input, ClaimsPrincipal user, DentalDb db) =>
        {
            if (input.OperationId == Guid.Empty || input.FiscalPeriodId == Guid.Empty ||
                (input.Description?.Length ?? 0) > 300)
                return Results.BadRequest(new { error = "invalid_reversal_request" });

            var tenant = Security.Clinic(user).ToString("D");
            var original = await db.JournalEntries.AsNoTracking()
                .SingleOrDefaultAsync(x => x.TenantId == tenant && x.Id == id);
            if (original is null) return Results.NotFound();
            var reversalDescription = string.IsNullOrWhiteSpace(input.Description)
                ? "Reversal of " + original.EntryNumber
                : input.Description.Trim();

            var existing = await db.JournalEntries.AsNoTracking()
                .SingleOrDefaultAsync(x => x.TenantId == tenant && x.OperationId == input.OperationId);
            if (existing is not null)
            {
                if (existing.ReversalOfId != id || existing.FiscalPeriodId != input.FiscalPeriodId ||
                    existing.AccountingDate != input.AccountingDate || existing.Description != reversalDescription)
                    return Results.Conflict(new { error = "operation_payload_mismatch" });
                if (existing.Status != "posted")
                    return Results.Conflict(new { error = "reversal_not_posted" });
                return Results.Ok(new { existing.Id, existing.EntryNumber, existing.Status, existing.PostedAt, repeated = true });
            }

            if (original.Status != "posted") return Results.Conflict(new { error = "only_posted_entries_can_be_reversed" });
            if (await db.JournalEntries.AnyAsync(x => x.TenantId == tenant && x.ReversalOfId == id))
                return Results.Conflict(new { error = "journal_entry_already_reversed" });

            var period = await db.FiscalPeriods.AsNoTracking()
                .SingleOrDefaultAsync(x => x.TenantId == tenant && x.Id == input.FiscalPeriodId);
            if (period is null || period.Status != "open" ||
                input.AccountingDate < period.StartsOn || input.AccountingDate > period.EndsOn)
                return Results.Conflict(new { error = "fiscal_period_not_open_or_date_outside_period" });

            var originalLines = await db.JournalLines.AsNoTracking()
                .Where(x => x.TenantId == tenant && x.JournalEntryId == id)
                .OrderBy(x => x.LineNumber).ToListAsync();
            if (!FinanceLedgerRules.Balanced(originalLines))
                return Results.Conflict(new { error = "original_journal_not_balanced" });

            var reversal = new JournalEntry
            {
                ClinicId = Security.Clinic(user),
                FiscalPeriodId = input.FiscalPeriodId,
                OperationId = input.OperationId,
                EntryNumber = "JRN-" + Guid.NewGuid().ToString("N").ToUpperInvariant(),
                AccountingDate = input.AccountingDate,
                Description = reversalDescription,
                SourceType = "reversal",
                SourceId = original.Id,
                ReversalOfId = original.Id,
                CreatedBy = Security.Actor(user)
            };
            db.JournalEntries.Add(reversal);
            try { await db.SaveChangesAsync(); }
            catch (DbUpdateException) { return Results.Conflict(new { error = "journal_reversal_conflict" }); }

            foreach (var line in originalLines)
            {
                db.JournalLines.Add(new JournalLine
                {
                    ClinicId = Security.Clinic(user),
                    JournalEntryId = reversal.Id,
                    AccountId = line.AccountId,
                    LineNumber = line.LineNumber,
                    Description = ("Reversal: " + line.Description)[..Math.Min(300, ("Reversal: " + line.Description).Length)],
                    DebitMru = line.CreditMru,
                    CreditMru = line.DebitMru
                });
            }
            try { await db.SaveChangesAsync(); }
            catch (DbUpdateException) { return Results.Conflict(new { error = "journal_reversal_conflict" }); }

            reversal.Status = "posted";
            reversal.PostedAt = DateTimeOffset.UtcNow;
            reversal.PostedBy = Security.Actor(user);
            reversal.Version++;
            reversal.UpdatedAt = DateTimeOffset.UtcNow;
            Security.Audit(db, user, "ledger.journal_entry.reversed", "journal_entry", reversal.Id);
            try { await db.SaveChangesAsync(); }
            catch (DbUpdateException) { return Results.Conflict(new { error = "journal_reversal_rejected" }); }
            return Results.Created("/api/v1/finance/journal-entries/" + reversal.Id,
                new { reversal.Id, reversal.EntryNumber, reversal.Status, reversal.PostedAt, reversal.ReversalOfId, repeated = false });
        }).RequireAuthorization("finance")
          .WithMetadata(new TenantTransactionMetadata(IsolationLevel.Serializable));

        routes.MapGet("/finance/journal-entries", async (
            Guid? periodId, ClaimsPrincipal user, DentalDb db) =>
        {
            var tenant = Security.Clinic(user).ToString("D");
            var query = db.JournalEntries.AsNoTracking().Where(x => x.TenantId == tenant);
            if (periodId is not null) query = query.Where(x => x.FiscalPeriodId == periodId.Value);
            return Results.Ok(await query.OrderByDescending(x => x.AccountingDate)
                .ThenByDescending(x => x.CreatedAt).Take(100)
                .Select(x => new { x.Id, x.EntryNumber, x.FiscalPeriodId, x.AccountingDate,
                    x.Description, x.SourceType, x.SourceId, x.Status, x.ReversalOfId,
                    x.PostedAt, x.Version }).ToListAsync());
        }).RequireAuthorization("finance");

        routes.MapGet("/finance/journal-entries/{id:guid}", async (
            Guid id, ClaimsPrincipal user, DentalDb db) =>
        {
            var tenant = Security.Clinic(user).ToString("D");
            var entry = await db.JournalEntries.AsNoTracking()
                .Where(x => x.TenantId == tenant && x.Id == id)
                .Select(x => new { x.Id, x.EntryNumber, x.FiscalPeriodId, x.AccountingDate,
                    x.Description, x.SourceType, x.SourceId, x.Status, x.ReversalOfId,
                    x.CreatedBy, x.PostedBy, x.PostedAt, x.CreatedAt, x.Version })
                .SingleOrDefaultAsync();
            if (entry is null) return Results.NotFound();
            var lines = await db.JournalLines.AsNoTracking()
                .Where(x => x.TenantId == tenant && x.JournalEntryId == id)
                .Join(db.LedgerAccounts.AsNoTracking(),
                    line => new { line.TenantId, line.AccountId },
                    account => new { account.TenantId, AccountId = account.Id },
                    (line, account) => new { line.LineNumber, line.Description,
                        line.DebitMru, line.CreditMru, account.Id, account.Code, account.Name })
                .OrderBy(x => x.LineNumber).ToListAsync();
            return Results.Ok(new { entry, lines });
        }).RequireAuthorization("finance");

        routes.MapGet("/finance/reports/trial-balance", async (
            Guid periodId, ClaimsPrincipal user, DentalDb db) =>
        {
            var tenant = Security.Clinic(user).ToString("D");
            var period = await db.FiscalPeriods.AsNoTracking()
                .SingleOrDefaultAsync(x => x.TenantId == tenant && x.Id == periodId);
            if (period is null) return Results.NotFound();
            var rows = await (
                from line in db.JournalLines.AsNoTracking()
                join entry in db.JournalEntries.AsNoTracking()
                    on new { line.TenantId, line.JournalEntryId } equals new { entry.TenantId, JournalEntryId = entry.Id }
                join account in db.LedgerAccounts.AsNoTracking()
                    on new { line.TenantId, line.AccountId } equals new { account.TenantId, AccountId = account.Id }
                where line.TenantId == tenant && entry.FiscalPeriodId == periodId && entry.Status == "posted"
                group new { line, account } by new { account.Id, account.Code, account.Name,
                    account.AccountClass, account.NormalBalance, account.PcmVersion } into g
                select new { g.Key.Id, g.Key.Code, g.Key.Name, g.Key.AccountClass,
                    g.Key.NormalBalance, g.Key.PcmVersion,
                    DebitMru = g.Sum(x => x.line.DebitMru),
                    CreditMru = g.Sum(x => x.line.CreditMru) }
            ).OrderBy(x => x.Code).ToListAsync();
            var totalDebit = rows.Sum(x => x.DebitMru);
            var totalCredit = rows.Sum(x => x.CreditMru);
            return Results.Ok(new { period.Id, period.Code, period.StartsOn, period.EndsOn,
                Currency = "MRU", Accounts = rows.Select(x => new {
                    x.Id, x.Code, x.Name, x.AccountClass, x.NormalBalance, x.PcmVersion,
                    x.DebitMru, x.CreditMru,
                    BalanceMru = x.NormalBalance == "debit" ? x.DebitMru - x.CreditMru : x.CreditMru - x.DebitMru
                }), TotalDebitMru = totalDebit, TotalCreditMru = totalCredit,
                IsBalanced = totalDebit == totalCredit });
        }).RequireAuthorization("finance");

        routes.MapGet("/finance/reports/profit-loss", async (
            DateOnly from, DateOnly to, ClaimsPrincipal user, DentalDb db) =>
        {
            if (from > to) return Results.BadRequest(new { error = "invalid_report_date_range" });
            var tenant = Security.Clinic(user).ToString("D");
            var rows = await (
                from line in db.JournalLines.AsNoTracking()
                join entry in db.JournalEntries.AsNoTracking()
                    on new { line.TenantId, line.JournalEntryId } equals new { entry.TenantId, JournalEntryId = entry.Id }
                join account in db.LedgerAccounts.AsNoTracking()
                    on new { line.TenantId, line.AccountId } equals new { account.TenantId, AccountId = account.Id }
                where line.TenantId == tenant && entry.Status == "posted" &&
                    entry.AccountingDate >= from && entry.AccountingDate <= to &&
                    (account.AccountClass == 6 || account.AccountClass == 7)
                group new { line, account } by new { account.Id, account.Code, account.Name,
                    account.AccountClass, account.NormalBalance } into g
                select new { g.Key.Id, g.Key.Code, g.Key.Name, g.Key.AccountClass,
                    g.Key.NormalBalance, DebitMru = g.Sum(x => x.line.DebitMru),
                    CreditMru = g.Sum(x => x.line.CreditMru) }
            ).OrderBy(x => x.Code).ToListAsync();
            var balances = rows.Select(x => new
            {
                x.Id, x.Code, x.Name, x.AccountClass, x.NormalBalance, x.DebitMru, x.CreditMru,
                BalanceMru = x.NormalBalance == "debit"
                    ? x.DebitMru - x.CreditMru
                    : x.CreditMru - x.DebitMru
            }).ToList();
            var revenue = balances.Where(x => x.AccountClass == 7).Sum(x => x.BalanceMru);
            var expenses = balances.Where(x => x.AccountClass == 6).Sum(x => x.BalanceMru);
            return Results.Ok(new { From = from, To = to, Currency = "MRU",
                Accounts = balances,
                RevenueMru = revenue, ExpensesMru = expenses, NetResultMru = revenue - expenses });
        }).RequireAuthorization("finance");

        routes.MapGet("/finance/reports/balance-sheet-accounts", async (
            DateOnly asOf, ClaimsPrincipal user, DentalDb db) =>
        {
            var tenant = Security.Clinic(user).ToString("D");
            var rows = await (
                from line in db.JournalLines.AsNoTracking()
                join entry in db.JournalEntries.AsNoTracking()
                    on new { line.TenantId, line.JournalEntryId } equals new { entry.TenantId, JournalEntryId = entry.Id }
                join account in db.LedgerAccounts.AsNoTracking()
                    on new { line.TenantId, line.AccountId } equals new { account.TenantId, AccountId = account.Id }
                where line.TenantId == tenant && entry.Status == "posted" &&
                    entry.AccountingDate <= asOf && account.AccountClass >= 1 && account.AccountClass <= 5
                group new { line, account } by new { account.Id, account.Code, account.Name,
                    account.AccountClass, account.NormalBalance } into g
                select new { g.Key.Id, g.Key.Code, g.Key.Name, g.Key.AccountClass,
                    g.Key.NormalBalance, DebitMru = g.Sum(x => x.line.DebitMru),
                    CreditMru = g.Sum(x => x.line.CreditMru) }
            ).OrderBy(x => x.Code).ToListAsync();
            return Results.Ok(new { AsOf = asOf, Currency = "MRU",
                Accounts = rows.Select(x => new { x.Id, x.Code, x.Name, x.AccountClass,
                    x.DebitMru, x.CreditMru,
                    BalanceMru = x.NormalBalance == "debit" ? x.DebitMru - x.CreditMru : x.CreditMru - x.DebitMru }),
                TotalDebitMru = rows.Sum(x => x.DebitMru),
                TotalCreditMru = rows.Sum(x => x.CreditMru),
                Note = "PCM account-class balances only; asset/liability/equity presentation requires accountant-approved account grouping." });
        }).RequireAuthorization("finance");

        return routes;
    }
}
