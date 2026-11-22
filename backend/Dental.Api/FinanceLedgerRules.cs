namespace Dental.Api;

public sealed record JournalLineInput(
    Guid AccountId, decimal DebitMru, decimal CreditMru, string Description);

public sealed record CreateLedgerAccount(
    string Code, string Name, int AccountClass, string NormalBalance,
    string PcmVersion, string? Description = null, Guid? ParentAccountId = null,
    bool IsPostable = true);

public sealed record CreateFiscalPeriod(string Code, DateOnly StartsOn, DateOnly EndsOn);
public sealed record SetLedgerAccountActive(bool Active);
public sealed record CreateJournalEntry(
    Guid OperationId, Guid FiscalPeriodId, DateOnly AccountingDate,
    string Description, string? SourceType, Guid? SourceId,
    IReadOnlyList<JournalLineInput>? Lines);
public sealed record ReverseJournalEntry(
    Guid OperationId, Guid FiscalPeriodId, DateOnly AccountingDate, string? Description);

public static class FinanceLedgerRules
{
    public const int MaximumLinesPerEntry = 100;
    public const decimal MaximumLineAmountMru = 100_000_000_000m;

    public static bool ValidPeriod(CreateFiscalPeriod input) =>
        !string.IsNullOrWhiteSpace(input.Code) && input.Code.Trim().Length <= 32 &&
        input.StartsOn <= input.EndsOn;

    public static bool ValidAccount(CreateLedgerAccount input) =>
        !string.IsNullOrWhiteSpace(input.Code) && input.Code.Trim().Length <= 24 &&
        input.Code.Trim().All(c => char.IsAsciiLetterOrDigit(c) || c is '-' or '_' or '.') &&
        !string.IsNullOrWhiteSpace(input.Name) && input.Name.Trim().Length <= 160 &&
        input.AccountClass is >= 0 and <= 9 &&
        input.NormalBalance is "debit" or "credit" &&
        !string.IsNullOrWhiteSpace(input.PcmVersion) && input.PcmVersion.Trim().Length <= 24 &&
        (input.Description?.Length ?? 0) <= 300 &&
        (input.ParentAccountId is null || input.ParentAccountId != Guid.Empty);

    public static bool ValidJournal(CreateJournalEntry input) =>
        input.OperationId != Guid.Empty && input.FiscalPeriodId != Guid.Empty &&
        !string.IsNullOrWhiteSpace(input.Description) && input.Description.Trim().Length <= 300 &&
        (input.SourceType?.Length ?? 0) <= 40 &&
        (string.IsNullOrWhiteSpace(input.SourceType) ||
            string.Equals(input.SourceType.Trim(), "manual", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(input.SourceType.Trim(), "adjustment", StringComparison.OrdinalIgnoreCase)) &&
        input.SourceId is null &&
        ValidLines(input.Lines);

    public static bool ValidLines(IReadOnlyCollection<JournalLineInput>? lines)
    {
        if (lines is null || lines.Count < 2 || lines.Count > MaximumLinesPerEntry)
            return false;

        foreach (var line in lines)
        {
            if (line.AccountId == Guid.Empty ||
                string.IsNullOrWhiteSpace(line.Description) ||
                line.Description.Trim().Length > 300 ||
                !ValidAmount(line.DebitMru) ||
                !ValidAmount(line.CreditMru) ||
                (line.DebitMru > 0m) == (line.CreditMru > 0m))
                return false;
        }

        var debit = lines.Sum(x => x.DebitMru);
        var credit = lines.Sum(x => x.CreditMru);
        return debit > 0m && debit == credit;
    }

    public static bool ValidAmount(decimal amount) =>
        amount >= 0m && amount <= MaximumLineAmountMru &&
        decimal.Round(amount, 2, MidpointRounding.ToEven) == amount;

    public static bool Balanced(IReadOnlyCollection<JournalLine> lines) =>
        lines.Count >= 2 &&
        lines.Sum(x => x.DebitMru) > 0m &&
        lines.Sum(x => x.DebitMru) == lines.Sum(x => x.CreditMru) &&
        lines.All(x => ValidAmount(x.DebitMru) && ValidAmount(x.CreditMru) &&
                       ((x.DebitMru > 0m) != (x.CreditMru > 0m)));

    public static bool Matches(
        JournalEntry stored, CreateJournalEntry input, IReadOnlyList<JournalLine> lines)
    {
        if (stored.FiscalPeriodId != input.FiscalPeriodId ||
            stored.AccountingDate != input.AccountingDate ||
            stored.Description != input.Description.Trim() ||
            stored.SourceType != (string.IsNullOrWhiteSpace(input.SourceType) ? "manual" : input.SourceType.Trim()) ||
            stored.SourceId != input.SourceId || lines.Count != input.Lines!.Count)
            return false;

        var ordered = lines.OrderBy(x => x.LineNumber).ToArray();
        for (var i = 0; i < ordered.Length; i++)
        {
            var expected = input.Lines[i];
            var actual = ordered[i];
            if (actual.AccountId != expected.AccountId ||
                actual.DebitMru != expected.DebitMru ||
                actual.CreditMru != expected.CreditMru ||
                actual.Description != expected.Description.Trim())
                return false;
        }
        return true;
    }
}
