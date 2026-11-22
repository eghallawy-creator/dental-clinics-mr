using Microsoft.EntityFrameworkCore;

namespace Dental.Api;

public sealed partial class DentalDb
{
    private static void ConfigureClinicalReferences(ModelBuilder b)
    {
        // Both parts of each relationship carry the tenant identity. Database FKs
        // continue to enforce this when EF filters are bypassed by trusted tools.
        b.Entity<Patient>().HasAlternateKey(x => new { x.TenantId, x.Id });
        b.Entity<Invoice>().HasAlternateKey(x => new { x.TenantId, x.Id });
        b.Entity<DentalChair>().HasAlternateKey(x => new { x.TenantId, x.Id });
        b.Entity<Appointment>().HasAlternateKey(x => new { x.TenantId, x.Id });
        foreach (var type in new[] { typeof(Visit), typeof(Appointment), typeof(Invoice),
            typeof(MedicalAlert), typeof(ToothFinding), typeof(TreatmentPlanItem),
            typeof(LabCase), typeof(SyntheticPatientImage), typeof(MedicalFile),
            typeof(AppointmentWaitlistEntry) })
            b.Entity(type).HasOne(typeof(Patient)).WithMany()
                .HasForeignKey("TenantId", "PatientId").HasPrincipalKey("TenantId", "Id")
                .OnDelete(DeleteBehavior.Restrict);

        foreach (var (type, actorColumn) in new[] {
            (typeof(Visit), "DentistId"), (typeof(Appointment), "DentistId"),
            (typeof(AppointmentWaitlistEntry), "DentistId"), (typeof(AuditEvent), "ActorId"),
            (typeof(MedicalAlert), "AuthorId"), (typeof(ToothFinding), "AuthorId"),
            (typeof(TreatmentPlanItem), "AuthorId"), (typeof(LabCase), "AuthorId"),
            (typeof(SyntheticPatientImage), "AuthorId"), (typeof(MedicalFile), "UploadedById"),
            (typeof(PaymentRefund), "ActorId") })
            b.Entity(type).HasOne(typeof(StaffUser)).WithMany()
                .HasForeignKey("TenantId", actorColumn).HasPrincipalKey("TenantId", "Id")
                .OnDelete(DeleteBehavior.Restrict);

        b.Entity<Appointment>().HasOne<DentalChair>().WithMany()
            .HasForeignKey(x => new { x.TenantId, x.ChairId })
            .HasPrincipalKey(x => new { x.TenantId, x.Id }).OnDelete(DeleteBehavior.Restrict);
        b.Entity<Payment>().HasOne<Invoice>().WithMany()
            .HasForeignKey(x => new { x.TenantId, x.InvoiceId })
            .HasPrincipalKey(x => new { x.TenantId, x.Id }).OnDelete(DeleteBehavior.Restrict);
        b.Entity<TreatmentPlanItem>().HasOne<Invoice>().WithMany()
            .HasForeignKey(x => new { x.TenantId, x.InvoiceId })
            .HasPrincipalKey(x => new { x.TenantId, x.Id }).OnDelete(DeleteBehavior.Restrict);
        b.Entity<AppointmentWaitlistEntry>().HasOne<Appointment>().WithMany()
            .HasForeignKey(x => new { x.TenantId, x.BookedAppointmentId })
            .HasPrincipalKey(x => new { x.TenantId, x.Id }).OnDelete(DeleteBehavior.Restrict);
        b.Entity<TreatmentPlanItem>().ToTable(table => table.HasCheckConstraint(
            "CK_TreatmentPlanItems_BillingState",
            "(\"InvoiceId\" IS NULL AND \"BilledAt\" IS NULL) OR (\"InvoiceId\" IS NOT NULL AND \"BilledAt\" IS NOT NULL AND \"Status\" = 'completed')"));
        b.Entity<AppointmentWaitlistEntry>().ToTable(table => {
            table.HasCheckConstraint("CK_AppointmentWaitlist_PreferredDays", "cardinality(\"PreferredDays\") <= 7 AND \"PreferredDays\" <@ ARRAY['MONDAY','TUESDAY','WEDNESDAY','THURSDAY','FRIDAY','SATURDAY','SUNDAY']::text[]");
            table.HasCheckConstraint("CK_AppointmentWaitlist_PreferredTime", "\"PreferredTime\" IN ('any','morning','afternoon','evening')");
            table.HasCheckConstraint("CK_AppointmentWaitlist_Status", "\"Status\" IN ('active','notified','booked','cancelled')");
            table.HasCheckConstraint("CK_AppointmentWaitlist_Version", "\"Version\" >= 1");
            table.HasCheckConstraint("CK_AppointmentWaitlist_BookedState", "(\"Status\" = 'booked' AND \"BookedAt\" IS NOT NULL AND \"BookedAppointmentId\" IS NOT NULL) OR (\"Status\" <> 'booked' AND \"BookedAt\" IS NULL AND \"BookedAppointmentId\" IS NULL)");
            table.HasCheckConstraint("CK_AppointmentWaitlist_NotifiedState", "\"Status\" <> 'notified' OR \"NotifiedAt\" IS NOT NULL");
        });
        b.Entity<MedicalFile>().ToTable(table => {
            table.HasCheckConstraint("CK_MedicalFiles_ByteLength", "\"ByteLength\" BETWEEN 1 AND 67108864");
            table.HasCheckConstraint("CK_MedicalFiles_ContentType", "\"ContentType\" IN ('image/png','image/jpeg','application/pdf','application/dicom')");
            table.HasCheckConstraint("CK_MedicalFiles_ObjectKey", "\"ObjectKey\" ~ '^medical-files/[0-9a-f]{32}$'");
            table.HasCheckConstraint("CK_MedicalFiles_Sha256Hex", "\"Sha256Hex\" ~ '^[0-9A-F]{64}$'");
        });
    }
}
