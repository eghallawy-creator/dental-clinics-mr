using Dental.Api;
using Xunit;

namespace Dental.Api.Tests;

public sealed class ValidationTests {
    [Theory]
    [InlineData(11, true)]
    [InlineData(18, true)]
    [InlineData(36, true)]
    [InlineData(48, true)]
    [InlineData(51, true)]
    [InlineData(85, true)]
    [InlineData(10, false)]
    [InlineData(19, false)]
    [InlineData(49, false)]
    [InlineData(56, false)]
    [InlineData(99, false)]
    public void ToothFdi_IsChecked(int tooth, bool expected) =>
        Assert.Equal(expected, Validation.Tooth(tooth));

    [Theory]
    [InlineData("Synthetic Patient", true)]
    [InlineData("  ", false)]
    [InlineData("", false)]
    public void PatientName_IsChecked(string value, bool expected) =>
        Assert.Equal(expected, Validation.Name(value));

    [Theory]
    [InlineData(100, true)]
    [InlineData(0.01, true)]
    [InlineData(0, false)]
    [InlineData(-5, false)]
    [InlineData(15.555, false)]
    public void PaymentAmounts_AreChecked(double amount, bool expected) =>
        Assert.Equal(expected, Validation.Amount((decimal)amount));
}
