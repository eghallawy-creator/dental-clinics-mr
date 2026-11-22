using Dental.Api;
using Xunit;

namespace Dental.Api.Tests;

public sealed class FinanceLedgerRulesTests
{
    [Fact]
    public void JournalRequiresAtLeastTwoLinesAndBalancedDebitsAndCredits()
    {
        var valid = new[]
        {
            new JournalLineInput(Guid.NewGuid(), 125m, 0m, "Cash"),
            new JournalLineInput(Guid.NewGuid(), 0m, 125m, "Revenue")
        };
        Assert.True(FinanceLedgerRules.ValidLines(valid));
        Assert.False(FinanceLedgerRules.ValidLines(valid[..1]));
        Assert.False(FinanceLedgerRules.ValidLines(new[]
        {
            valid[0], new JournalLineInput(Guid.NewGuid(), 0m, 124m, "Revenue")
        }));
    }

    [Fact]
    public void JournalRejectsNegativeDualSidedAndOverPrecisionLines()
    {
        var account = Guid.NewGuid();
        Assert.False(FinanceLedgerRules.ValidLines(new[]
        {
            new JournalLineInput(account, -1m, 0m, "bad"),
            new JournalLineInput(Guid.NewGuid(), 0m, 1m, "offset")
        }));
        Assert.False(FinanceLedgerRules.ValidLines(new[]
        {
            new JournalLineInput(account, 10m, 1m, "both sides"),
            new JournalLineInput(Guid.NewGuid(), 0m, 11m, "offset")
        }));
        Assert.False(FinanceLedgerRules.ValidLines(new[]
        {
            new JournalLineInput(account, 10.001m, 0m, "precision"),
            new JournalLineInput(Guid.NewGuid(), 0m, 10.001m, "offset")
        }));
    }

    [Fact]
    public void FiscalPeriodsMustHaveValidOrderedDates()
    {
        Assert.True(FinanceLedgerRules.ValidPeriod(
            new CreateFiscalPeriod("FY-2026", new DateOnly(2026,1,1), new DateOnly(2026,12,31))));
        Assert.False(FinanceLedgerRules.ValidPeriod(
            new CreateFiscalPeriod("FY-2026", new DateOnly(2026,12,31), new DateOnly(2026,1,1))));
    }

    [Fact]
    public void PersistedJournalMustBeBalancedAndOneSidedPerLine()
    {
        var lines = new[]
        {
            new JournalLine { LineNumber = 1, DebitMru = 80m, CreditMru = 0m },
            new JournalLine { LineNumber = 2, DebitMru = 0m, CreditMru = 80m }
        };
        Assert.True(FinanceLedgerRules.Balanced(lines));
        lines[1].CreditMru = 79m;
        Assert.False(FinanceLedgerRules.Balanced(lines));
    }

    [Fact]
    public void IdempotentJournalReplayMustMatchExactPayload()
    {
        var period = Guid.NewGuid();
        var accountDebit = Guid.NewGuid();
        var accountCredit = Guid.NewGuid();
        var input = new CreateJournalEntry(Guid.NewGuid(), period,
            new DateOnly(2026,11,22), "Manual entry", "manual", null,
            new[]
            {
                new JournalLineInput(accountDebit, 25m, 0m, "Cash"),
                new JournalLineInput(accountCredit, 0m, 25m, "Revenue")
            });
        var stored = new JournalEntry
        {
            FiscalPeriodId = period, AccountingDate = input.AccountingDate,
            Description = input.Description, SourceType = "manual"
        };
        var lines = new[]
        {
            new JournalLine { LineNumber = 1, AccountId = accountDebit, DebitMru = 25m, Description = "Cash" },
            new JournalLine { LineNumber = 2, AccountId = accountCredit, CreditMru = 25m, Description = "Revenue" }
        };
        Assert.True(FinanceLedgerRules.Matches(stored, input, lines));
        Assert.False(FinanceLedgerRules.Matches(stored,
            input with { Description = "Different entry" }, lines));
    }

    [Fact]
    public void AccountRequiresPcmClassAndNormalBalance()
    {
        Assert.True(FinanceLedgerRules.ValidAccount(
            new CreateLedgerAccount("571", "Caisse", 5, "debit", "PCM96")));
        Assert.False(FinanceLedgerRules.ValidAccount(
            new CreateLedgerAccount("571", "Caisse", 10, "debit", "PCM96")));
        Assert.False(FinanceLedgerRules.ValidAccount(
            new CreateLedgerAccount("571", "Caisse", 5, "sideways", "PCM96")));
    }
}
