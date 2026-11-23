namespace Dental.Api;

public static class VisitIdempotency
{
    public static bool Matches(
        Visit existing,
        Guid patientId,
        Guid dentistId,
        int? toothFdi,
        string normalizedClinicalNote,
        Guid? expectedId = null)
        => (!expectedId.HasValue || existing.Id == expectedId.Value)
           && existing.PatientId == patientId
           && existing.DentistId == dentistId
           && existing.ToothFdi == toothFdi
           && existing.ClinicalNote == normalizedClinicalNote;
}
