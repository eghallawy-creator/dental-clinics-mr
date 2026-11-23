using Dental.Api;
using Xunit;

namespace Dental.Api.Tests;

public sealed class VisitIdempotencyTests
{
    private static Visit Existing() => new()
    {
        ClinicId = Guid.Parse("aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"),
        OperationId = Guid.Parse("bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"),
        PatientId = Guid.Parse("cccccccc-cccc-cccc-cccc-cccccccccccc"),
        DentistId = Guid.Parse("dddddddd-dddd-dddd-dddd-dddddddddddd"),
        ToothFdi = 36,
        ClinicalNote = "Occlusal restoration"
    };

    [Fact]
    public void Same_payload_and_actor_is_a_safe_retry()
    {
        var visit = Existing();
        Assert.True(VisitIdempotency.Matches(
            visit, visit.PatientId, visit.DentistId, 36, "Occlusal restoration"));
    }

    [Theory]
    [InlineData("patient")]
    [InlineData("dentist")]
    [InlineData("tooth")]
    [InlineData("note")]
    [InlineData("id")]
    public void Changed_payload_or_actor_is_rejected(string changedField)
    {
        var visit = Existing();
        var patientId = visit.PatientId;
        var dentistId = visit.DentistId;
        int? tooth = visit.ToothFdi;
        var note = visit.ClinicalNote;

        switch (changedField)
        {
            case "patient": patientId = Guid.NewGuid(); break;
            case "dentist": dentistId = Guid.NewGuid(); break;
            case "tooth": tooth = 37; break;
            case "note": note = "Different clinical note"; break;
            case "id": expectedId = Guid.NewGuid(); break;
        }

        Assert.False(VisitIdempotency.Matches(visit, patientId, dentistId, tooth, note, expectedId));
    }
}
