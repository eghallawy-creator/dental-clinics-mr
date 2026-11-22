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
