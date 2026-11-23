namespace Dental.Api;

public static class VisitIdempotency
{
    public static bool Matches(
        Visit existing,
        Guid patientId,
        Guid dentistId,
        int? toothFdi,
        string normalizedClinicalNote)
        => existing.PatientId == patientId
           && existing.DentistId == dentistId
           && existing.ToothFdi == toothFdi
           && existing.ClinicalNote == normalizedClinicalNote;
}
