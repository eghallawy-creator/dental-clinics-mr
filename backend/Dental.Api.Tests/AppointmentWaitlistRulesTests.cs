using Dental.Api;
using Xunit;

namespace Dental.Api.Tests;

public sealed class AppointmentWaitlistRulesTests
{
    [Fact]
    public void PreferredDaysAreNormalizedValuesAndCannotRepeat()
    {
        Assert.True(AppointmentWaitlistRules.ValidPreferences(
            new[] { "MONDAY", "FRIDAY" }, "morning"));
        Assert.True(AppointmentWaitlistRules.ValidPreferences(
            Array.Empty<string>(), "any"));
        Assert.False(AppointmentWaitlistRules.ValidPreferences(
            new[] { "FUNDAY" }, "any"));
        Assert.False(AppointmentWaitlistRules.ValidPreferences(
            new[] { "MONDAY", "MONDAY" }, "any"));
        Assert.False(AppointmentWaitlistRules.ValidPreferences(
            Enumerable.Repeat("MONDAY", 8).ToArray(), "any"));
        Assert.False(AppointmentWaitlistRules.ValidPreferences(
            Array.Empty<string>(), "overnight"));
    }

    [Theory]
    [InlineData("active", true)]
    [InlineData("notified", true)]
    [InlineData("booked", false)]
    [InlineData("cancelled", false)]
    public void OnlyActiveOrNotifiedEntriesCanMatch(string status, bool expected)
    {
        var entry = new AppointmentWaitlistEntry
        {
            Status = status,
            PreferredDays = ["TUESDAY"],
            PreferredTime = "morning"
        };
        Assert.Equal(expected, AppointmentWaitlistRules.Matches(
            entry, new DateTimeOffset(2026, 12, 1, 9, 0, 0, TimeSpan.Zero), null));
    }

    [Fact]
    public void MatchingHonoursDayTimeAndPreferredDentist()
    {
        var dentist = Guid.NewGuid();
        var entry = new AppointmentWaitlistEntry
        {
            Status = "active",
            PreferredDays = ["TUESDAY"],
            PreferredTime = "morning",
            DentistId = dentist
        };
        var matching = new DateTimeOffset(2026, 12, 1, 9, 0, 0, TimeSpan.Zero);
        var wrongDay = new DateTimeOffset(2026, 12, 2, 9, 0, 0, TimeSpan.Zero);
        var wrongTime = new DateTimeOffset(2026, 12, 1, 14, 0, 0, TimeSpan.Zero);

        Assert.True(AppointmentWaitlistRules.Matches(entry, matching, dentist));
        Assert.False(AppointmentWaitlistRules.Matches(entry, matching, null));
        Assert.False(AppointmentWaitlistRules.Matches(entry, wrongDay, dentist));
        Assert.False(AppointmentWaitlistRules.Matches(entry, wrongTime, dentist));
    }
    [Fact]
    public void MatchingUsesMauritaniaUtcTimeRegardlessOfCallerOffset()
    {
        var entry = new AppointmentWaitlistEntry
        {
            Status = "active", PreferredDays = ["TUESDAY"], PreferredTime = "morning"
        };
        // 12:30 at UTC+3 is 09:30 in Mauritania, still the morning window.
        var offsetInstant = new DateTimeOffset(2026, 12, 1, 12, 30, 0, TimeSpan.FromHours(3));
        Assert.True(AppointmentWaitlistRules.Matches(entry, offsetInstant, null));
        Assert.True(AppointmentWaitlistRules.Matches(entry, offsetInstant.ToUniversalTime(), null));
    }
}
