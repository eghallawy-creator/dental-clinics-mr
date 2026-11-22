using Dental.Api;
using Xunit;

namespace Dental.Api.Tests;

public sealed class MedicationRequestRulesTests
{
    private static MedicationRequestInput Valid(DateTimeOffset? validUntil = null) => new(
        Guid.NewGuid(), "SYNTH-MED-001", "SYNTHETIC MEDICATION", "500 mg",
        "capsule", "1 capsule", "oral", "every 8 hours", 5, 15,
        "capsule", 0, "SYNTHETIC TEST ONLY", "routine", false, validUntil);

    [Fact]
    public void AcceptsValidPrescriptionInput()
    {
        Assert.True(MedicationRequestRules.Validate(Valid(), DateTimeOffset.UtcNow));
    }

    [Theory]
    [InlineData(0)]
    [InlineData(366)]
    public void RejectsDurationOutsideSafeBound(int days)
    {
        Assert.False(MedicationRequestRules.Validate(
            Valid() with { DurationDays = days }, DateTimeOffset.UtcNow));
    }

    [Fact]
    public void RejectsEmptyOperationAndInvalidQuantityPrecision()
    {
        var input = Valid();
        Assert.False(MedicationRequestRules.Validate(input with { OperationId = Guid.Empty }, DateTimeOffset.UtcNow));
        Assert.False(MedicationRequestRules.Validate(input with { Quantity = 1.0001m }, DateTimeOffset.UtcNow));
        Assert.False(MedicationRequestRules.Validate(input with { Quantity = 0m }, DateTimeOffset.UtcNow));
    }

    [Fact]
    public void RejectsExpiredPrescriptionValidity()
    {
        var now = DateTimeOffset.UtcNow;
        Assert.False(MedicationRequestRules.Validate(Valid(now.AddMinutes(-1)), now));
    }

    [Fact]
    public void SigningIsAllowedOnlyFromDraftAndBeforeExpiry()
    {
        var now = DateTimeOffset.UtcNow;
        var request = new MedicationRequest { Status = "draft", ValidUntil = now.AddDays(1) };
        Assert.True(MedicationRequestRules.CanSign(request, now));
        request.Status = "active";
        Assert.False(MedicationRequestRules.CanSign(request, now));
        request.Status = "draft";
        request.ValidUntil = now.AddSeconds(-1);
        Assert.False(MedicationRequestRules.CanSign(request, now));
    }

    [Theory]
    [InlineData("draft", true)]
    [InlineData("active", true)]
    [InlineData("on_hold", true)]
    [InlineData("completed", false)]
    [InlineData("entered_in_error", false)]
    [InlineData("cancelled", false)]
    public void CancellationUsesExplicitLifecycle(string status, bool allowed)
    {
        Assert.Equal(allowed, MedicationRequestRules.CanCancel(status));
    }

    [Fact]
    public void IdempotentReplayMustMatchOriginalPatientAndPrescriber()
    {
        var stored = new MedicationRequest {
            PatientId = Guid.NewGuid(),
            PrescriberId = Guid.NewGuid()
        };
        Assert.True(MedicationRequestRules.CanReplay(stored, stored.PatientId, stored.PrescriberId));
        Assert.False(MedicationRequestRules.CanReplay(stored, Guid.NewGuid(), stored.PrescriberId));
        Assert.False(MedicationRequestRules.CanReplay(stored, stored.PatientId, Guid.NewGuid()));
    }

    [Fact]
    public void CancellationReplayRequiresOriginalPrescriberOrOwner()
    {
        var request = new MedicationRequest { PrescriberId = Guid.NewGuid() };
        Assert.True(MedicationRequestRules.CanManage(request, request.PrescriberId, false));
        Assert.True(MedicationRequestRules.CanManage(request, Guid.NewGuid(), true));
        Assert.False(MedicationRequestRules.CanManage(request, Guid.NewGuid(), false));
    }

    [Fact]
    public void PrintProjectionRejectsUnsignedCancelledAndExpiredRequests()
    {
        var now = DateTimeOffset.UtcNow;
        var request = new MedicationRequest {
            Status = "active", SignedAt = now.AddMinutes(-1), ValidUntil = now.AddMinutes(1)
        };
        Assert.True(MedicationRequestRules.CanPrint(request, now));
        Assert.False(MedicationRequestRules.CanPrint(request, now.AddMinutes(2)));
        request.Status = "cancelled";
        Assert.False(MedicationRequestRules.CanPrint(request, now));
        request.Status = "active";
        request.SignedAt = null;
        Assert.False(MedicationRequestRules.CanPrint(request, now));
    }

    [Fact]
    public void IdempotencyRejectsChangedPayload()
    {
        var input = Valid();
        var stored = new MedicationRequest {
            OperationId = input.OperationId, MedicationCode = input.MedicationCode,
            MedicationName = input.MedicationName, Strength = input.Strength, Form = input.Form,
            Dose = input.Dose, Route = input.Route, Frequency = input.Frequency,
            DurationDays = input.DurationDays, Quantity = input.Quantity,
            QuantityUnit = input.QuantityUnit, RefillsAllowed = input.RefillsAllowed,
            Instructions = input.Instructions ?? "", Priority = input.Priority,
            SubstitutionAllowed = input.SubstitutionAllowed, ValidUntil = input.ValidUntil
        };
        Assert.True(MedicationRequestRules.Matches(stored, input));
        Assert.False(MedicationRequestRules.Matches(stored, input with { MedicationName = "DIFFERENT DRUG" }));
    }
}
