using System.ComponentModel.DataAnnotations.Schema;
using System.Text.Json.Serialization;
using Finbuckle.MultiTenant.Abstractions;
using Microsoft.EntityFrameworkCore.Storage.ValueConversion;
using Finbuckle.MultiTenant.EntityFrameworkCore;
using Finbuckle.MultiTenant.EntityFrameworkCore.Extensions;
using Microsoft.EntityFrameworkCore;

namespace Dental.Api;
public static class Roles {
    public const string Owner="owner", Dentist="dentist", Assistant="assistant", Reception="reception", Accountant="accountant";
    public const string PlatformAdmin="platform_admin";
}
public static class ClinicStatuses {
    public const string Active = "active";
    public const string Suspended = "suspended";
}

public sealed class Clinic {
    public Guid Id {get;set;}=Guid.NewGuid();
    public string Name {get;set;}="";
    public int MaxUsers {get;set;}=5;
    public string Status {get;set;}=ClinicStatuses.Active;
    public DateTimeOffset CreatedAt {get;set;}=DateTimeOffset.UtcNow;
    public DateTimeOffset? SuspendedAt {get;set;}
    public string? SuspensionReason {get;set;}
    public int Version {get;set;}=1;
}

public sealed class PlatformAdmin {
    public Guid Id {get;set;}=Guid.NewGuid();
    public string DisplayName {get;set;}="Platform Administrator";
    public string EmailNormalized {get;set;}="";
    public string PasswordHash {get;set;}="";
    public bool Active {get;set;}=true;
    public DateTimeOffset CreatedAt {get;set;}=DateTimeOffset.UtcNow;
}

/// <summary>Platform-level metadata audit. It deliberately contains no patient or clinical fields.</summary>
public sealed class PlatformAuditEvent {
    public Guid Id {get;set;}=Guid.NewGuid();
    public Guid ActorId {get;set;}
    public Guid? ClinicId {get;set;}
    public string Action {get;set;}="";
    public string Reason {get;set;}="";
    public DateTimeOffset Timestamp {get;set;}=DateTimeOffset.UtcNow;
}
public static class SubscriptionStatuses {
    public const string Trial="trial", Active="active", PastDue="past_due",
        Cancelled="cancelled", Expired="expired", Replaced="replaced";
}

public sealed class SubscriptionPlan {
    public Guid Id {get;set;}=Guid.NewGuid();
    public string Code {get;set;}="";
    public string Name {get;set;}="";
    public string? Description {get;set;}
    public decimal MonthlyPriceMru {get;set;}
    public int MaxUsers {get;set;}=5;
    public bool Active {get;set;}=true;
    public DateTimeOffset CreatedAt {get;set;}=DateTimeOffset.UtcNow;
    public DateTimeOffset UpdatedAt {get;set;}=DateTimeOffset.UtcNow;
}

/// <summary>Historical subscription assignment. Price and seat limit are snapshots, not live plan values.</summary>
public sealed class ClinicSubscription {
    public Guid Id {get;set;}=Guid.NewGuid();
    public Guid ClinicId {get;set;}
    public Guid PlanId {get;set;}
    public string Status {get;set;}=SubscriptionStatuses.Trial;
    public decimal MonthlyPriceMru {get;set;}
    public int MaxUsers {get;set;}=5;
    public DateTimeOffset StartsAt {get;set;}=DateTimeOffset.UtcNow;
    public DateTimeOffset? TrialEndsAt {get;set;}
    public DateTimeOffset? EndsAt {get;set;}
    public bool IsCurrent {get;set;}=true;
    public DateTimeOffset CreatedAt {get;set;}=DateTimeOffset.UtcNow;
    public DateTimeOffset UpdatedAt {get;set;}=DateTimeOffset.UtcNow;
}

public sealed class StaffUser {
    public Guid Id {get;set;}=Guid.NewGuid();
    [JsonIgnore]
    public string? TenantId {get;set;}
    [NotMapped]
    public Guid ClinicId {
        get=>Guid.TryParse(TenantId,out var value)?value:Guid.Empty;
        set=>TenantId=value==Guid.Empty?string.Empty:value.ToString("D");
    }
    public string Name {get;set;}="";
    public string EmailNormalized {get;set;}="";
    public string PasswordHash {get;set;}="";
    public string Role {get;set;}=Roles.Owner;
    public bool Active {get;set;}=true;
}
public sealed class Patient {
    public Guid Id {get;set;}=Guid.NewGuid();
    [JsonIgnore]
    public string? TenantId {get;set;}
    [NotMapped]
    public Guid ClinicId {
        get=>Guid.TryParse(TenantId,out var value)?value:Guid.Empty;
        set=>TenantId=value==Guid.Empty?string.Empty:value.ToString("D");
    }
    public Guid OperationId {get;set;}
    public string Name {get;set;}="";
    public string? Phone {get;set;}
    public int Version {get;set;}=1;
    public DateTimeOffset UpdatedAt {get;set;}=DateTimeOffset.UtcNow;
}
public sealed class Visit {
    public Guid Id {get;set;}=Guid.NewGuid();
    [JsonIgnore]
    public string? TenantId {get;set;}
    [NotMapped]
    public Guid ClinicId {
        get=>Guid.TryParse(TenantId,out var value)?value:Guid.Empty;
        set=>TenantId=value==Guid.Empty?string.Empty:value.ToString("D");
    }
    public Guid PatientId {get;set;}
    public Guid DentistId {get;set;}
    public int? ToothFdi {get;set;}
    public string ClinicalNote {get;set;}="";
    public DateTimeOffset OccurredAt {get;set;}=DateTimeOffset.UtcNow;
}
// Clinic-owned treatment chair. Staff may only book chairs belonging to their clinic.
public sealed class DentalChair {
    public Guid Id {get;set;}=Guid.NewGuid();
    [JsonIgnore]
    public string? TenantId {get;set;}
    [NotMapped]
    public Guid ClinicId {
        get=>Guid.TryParse(TenantId,out var value)?value:Guid.Empty;
        set=>TenantId=value==Guid.Empty?string.Empty:value.ToString("D");
    }
    public string Name {get;set;}="";
    public bool Active {get;set;}=true;
}
public sealed class Appointment {
    public Guid Id {get;set;}=Guid.NewGuid();
    [JsonIgnore]
    public string? TenantId {get;set;}
    [NotMapped]
    public Guid ClinicId {
        get=>Guid.TryParse(TenantId,out var value)?value:Guid.Empty;
        set=>TenantId=value==Guid.Empty?string.Empty:value.ToString("D");
    }
    public Guid PatientId {get;set;}
    public Guid OperationId {get;set;}
    public Guid? DentistId {get;set;}
    public Guid? ChairId {get;set;}
    public DateTimeOffset StartsAt {get;set;}
    public DateTimeOffset EndsAt {get;set;}
    public string Reason {get;set;}="";
    public string Status {get;set;}="scheduled";
    public int Version {get;set;}=1;
    public DateTimeOffset? CancelledAt {get;set;}
    public DateTimeOffset? CheckedInAt {get;set;}
    public DateTimeOffset? CheckedOutAt {get;set;}
}
public sealed class Invoice {
    public Guid Id {get;set;}=Guid.NewGuid();
    [JsonIgnore]
    public string? TenantId {get;set;}
    [NotMapped]
    public Guid ClinicId {
        get=>Guid.TryParse(TenantId,out var value)?value:Guid.Empty;
        set=>TenantId=value==Guid.Empty?string.Empty:value.ToString("D");
    }
    public Guid PatientId {get;set;}
    public Guid OperationId {get;set;}
    public decimal TotalMru {get;set;}
    public string Description {get;set;}="";
    public DateTimeOffset CreatedAt {get;set;}=DateTimeOffset.UtcNow;
}
public sealed class Payment {
    public Guid Id {get;set;}=Guid.NewGuid();
    [JsonIgnore]
    public string? TenantId {get;set;}
    [NotMapped]
    public Guid ClinicId {
        get=>Guid.TryParse(TenantId,out var value)?value:Guid.Empty;
        set=>TenantId=value==Guid.Empty?string.Empty:value.ToString("D");
    }
    public Guid InvoiceId {get;set;}
    public Guid OperationId {get;set;}
    public decimal AmountMru {get;set;}
    public string Method {get;set;}="cash";
    public DateTimeOffset CreatedAt {get;set;}=DateTimeOffset.UtcNow;
}
public sealed class FiscalPeriod {
    public Guid Id {get;set;}=Guid.NewGuid();
    [JsonIgnore] public string? TenantId {get;set;}
    [NotMapped] public Guid ClinicId {
        get=>Guid.TryParse(TenantId,out var value)?value:Guid.Empty;
        set=>TenantId=value==Guid.Empty?string.Empty:value.ToString("D");
    }
    public string Code {get;set;}="";
    public DateOnly StartsOn {get;set;}
    public DateOnly EndsOn {get;set;}
    public string Status {get;set;}="open";
    public DateTimeOffset? ClosedAt {get;set;}
    public Guid? ClosedBy {get;set;}
    public int Version {get;set;}=1;
    public DateTimeOffset CreatedAt {get;set;}=DateTimeOffset.UtcNow;
    public DateTimeOffset UpdatedAt {get;set;}=DateTimeOffset.UtcNow;
}
public sealed class LedgerAccount {
    public Guid Id {get;set;}=Guid.NewGuid();
    [JsonIgnore] public string? TenantId {get;set;}
    [NotMapped] public Guid ClinicId {
        get=>Guid.TryParse(TenantId,out var value)?value:Guid.Empty;
        set=>TenantId=value==Guid.Empty?string.Empty:value.ToString("D");
    }
    public string Code {get;set;}="";
    public string Name {get;set;}="";
    public string? Description {get;set;}
    public int AccountClass {get;set;}
    public string NormalBalance {get;set;}="debit";
    public string PcmVersion {get;set;}="PCM96";
    public Guid? ParentAccountId {get;set;}
    public bool IsPostable {get;set;}=true;
    public bool Active {get;set;}=true;
    public DateTimeOffset CreatedAt {get;set;}=DateTimeOffset.UtcNow;
    public DateTimeOffset UpdatedAt {get;set;}=DateTimeOffset.UtcNow;
}
public sealed class JournalEntry {
    public Guid Id {get;set;}=Guid.NewGuid();
    [JsonIgnore] public string? TenantId {get;set;}
    [NotMapped] public Guid ClinicId {
        get=>Guid.TryParse(TenantId,out var value)?value:Guid.Empty;
        set=>TenantId=value==Guid.Empty?string.Empty:value.ToString("D");
    }
    public Guid FiscalPeriodId {get;set;}
    public Guid OperationId {get;set;}
    public string EntryNumber {get;set;}="";
    public DateOnly AccountingDate {get;set;}
    public string Description {get;set;}="";
    public string SourceType {get;set;}="manual";
    public Guid? SourceId {get;set;}
    public string Status {get;set;}="draft";
    public Guid? ReversalOfId {get;set;}
    public Guid CreatedBy {get;set;}
    public Guid? PostedBy {get;set;}
    public DateTimeOffset? PostedAt {get;set;}
    public int Version {get;set;}=1;
    public DateTimeOffset CreatedAt {get;set;}=DateTimeOffset.UtcNow;
    public DateTimeOffset UpdatedAt {get;set;}=DateTimeOffset.UtcNow;
}
public sealed class JournalLine {
    public Guid Id {get;set;}=Guid.NewGuid();
    [JsonIgnore] public string? TenantId {get;set;}
    [NotMapped] public Guid ClinicId {
        get=>Guid.TryParse(TenantId,out var value)?value:Guid.Empty;
        set=>TenantId=value==Guid.Empty?string.Empty:value.ToString("D");
    }
    public Guid JournalEntryId {get;set;}
    public Guid AccountId {get;set;}
    public int LineNumber {get;set;}
    public string Description {get;set;}="";
    public decimal DebitMru {get;set;}
    public decimal CreditMru {get;set;}
    public DateTimeOffset CreatedAt {get;set;}=DateTimeOffset.UtcNow;
}

public sealed class TrustedDevice {
    public Guid Id {get;set;}=Guid.NewGuid();
    [JsonIgnore]
    public string? TenantId {get;set;}
    [NotMapped]
    public Guid ClinicId {
        get=>Guid.TryParse(TenantId,out var value)?value:Guid.Empty;
        set=>TenantId=value==Guid.Empty?string.Empty:value.ToString("D");
    }
    public Guid UserId {get;set;}
    public Guid DeviceId {get;set;}
    public string DeviceName {get;set;}="";
    public string SecretKeyVersion {get;set;}="v1";
    [JsonIgnore]
    public byte[] SecretNonce {get;set;}=[];
    [JsonIgnore]
    public byte[] SecretCiphertext {get;set;}=[];
    [JsonIgnore]
    public byte[] SecretTag {get;set;}=[];
    public bool Active {get;set;}=true;
    public int Version {get;set;}=1;
    public long LastLeaseIssuedAtUnixSeconds {get;set;}
    public DateTimeOffset CreatedAt {get;set;}=DateTimeOffset.UtcNow;
    public DateTimeOffset LastSeenAt {get;set;}=DateTimeOffset.UtcNow;
    public DateTimeOffset? RevokedAt {get;set;}
}

public sealed class SyncOperationReceipt {
    public Guid Id {get;set;}=Guid.NewGuid();
    [JsonIgnore]
    public string? TenantId {get;set;}
    [NotMapped]
    public Guid ClinicId {
        get=>Guid.TryParse(TenantId,out var value)?value:Guid.Empty;
        set=>TenantId=value==Guid.Empty?string.Empty:value.ToString("D");
    }
    public Guid DeviceId {get;set;}
    public Guid ClientId {get;set;}
    public int ClientOperationId {get;set;}
    public string PayloadSha256 {get;set;}="";
    public DateTimeOffset CreatedAt {get;set;}=DateTimeOffset.UtcNow;
}

public sealed class AuditEvent {
    public Guid Id {get;set;}=Guid.NewGuid();
    [JsonIgnore]
    public string? TenantId {get;set;}
    [NotMapped]
    public Guid ClinicId {
        get=>Guid.TryParse(TenantId,out var value)?value:Guid.Empty;
        set=>TenantId=value==Guid.Empty?string.Empty:value.ToString("D");
    }
    public Guid ActorId {get;set;}
    public string Action {get;set;}="";
    public string Subject {get;set;}="";
    public Guid SubjectId {get;set;}
    public DateTimeOffset Timestamp {get;set;}=DateTimeOffset.UtcNow;
}

public sealed class ToothFinding {
    public Guid Id {get;set;}=Guid.NewGuid();
    [JsonIgnore]
    public string? TenantId {get;set;}
    [NotMapped]
    public Guid ClinicId {
        get=>Guid.TryParse(TenantId,out var value)?value:Guid.Empty;
        set=>TenantId=value==Guid.Empty?string.Empty:value.ToString("D");
    }
    public Guid PatientId {get;set;}
    public Guid AuthorId {get;set;}
    public Guid OperationId {get;set;}
    public int ToothFdi {get;set;}
    public string Surface {get;set;}="all";
    public string Condition {get;set;}="healthy";
    public string Note {get;set;}="";
    public DateTimeOffset RecordedAt {get;set;}=DateTimeOffset.UtcNow;
}
public sealed class TreatmentPlanItem {
    public Guid Id {get;set;}=Guid.NewGuid();
    [JsonIgnore]
    public string? TenantId {get;set;}
    [NotMapped]
    public Guid ClinicId {
        get=>Guid.TryParse(TenantId,out var value)?value:Guid.Empty;
        set=>TenantId=value==Guid.Empty?string.Empty:value.ToString("D");
    }
    public Guid PatientId {get;set;}
    public Guid AuthorId {get;set;}
    public Guid OperationId {get;set;}
    public int? ToothFdi {get;set;}
    public string ProcedureName {get;set;}="";
    public decimal FeeMru {get;set;}
    public string Status {get;set;}="planned";
    public Guid? InvoiceId {get;set;}
    public DateTimeOffset? BilledAt {get;set;}
    public int Version {get;set;}=1;
    public DateTimeOffset CreatedAt {get;set;}=DateTimeOffset.UtcNow;
    public DateTimeOffset UpdatedAt {get;set;}=DateTimeOffset.UtcNow;
}

// One clinic's clinical alert. Never shared across tenants automatically.
public sealed class MedicalAlert
{
    public Guid Id {get;set;}=Guid.NewGuid();
    [JsonIgnore]
    public string? TenantId {get;set;}
    [NotMapped]
    public Guid ClinicId {
        get=>Guid.TryParse(TenantId,out var value)?value:Guid.Empty;
        set=>TenantId=value==Guid.Empty?string.Empty:value.ToString("D");
    }
    public Guid PatientId {get;set;}
    public Guid AuthorId {get;set;}
    public Guid OperationId {get;set;}
    public string Category {get;set;}="allergy";
    public string Name {get;set;}="";
    public string? Details {get;set;}
    public string Severity {get;set;}="unknown";
    public string Status {get;set;}="active";
    public int Version {get;set;}=1;
    public DateTimeOffset RecordedAt {get;set;}=DateTimeOffset.UtcNow;
    public DateTimeOffset? ResolvedAt {get;set;}
}

// Laboratory orders are clinic-owned, immutable at creation, and versioned for status changes.
public sealed class LabCase {
    public Guid Id {get;set;}=Guid.NewGuid();
    [JsonIgnore]
    public string? TenantId {get;set;}
    [NotMapped]
    public Guid ClinicId {
        get=>Guid.TryParse(TenantId,out var value)?value:Guid.Empty;
        set=>TenantId=value==Guid.Empty?string.Empty:value.ToString("D");
    }
    public Guid PatientId {get;set;}
    public Guid AuthorId {get;set;}
    public Guid OperationId {get;set;}
    public string LabName {get;set;}="";
    public string CaseType {get;set;}="";
    public int? ToothFdi {get;set;}
    public string? Shade {get;set;}
    public decimal FeeMru {get;set;}
    public string Note {get;set;}="";
    public string Status {get;set;}="sent";
    public int Version {get;set;}=1;
    public DateTimeOffset SentAt {get;set;}=DateTimeOffset.UtcNow;
    public DateTimeOffset? DueAt {get;set;}
    public DateTimeOffset? ReceivedAt {get;set;}
    public DateTimeOffset? SeatedAt {get;set;}
    public DateTimeOffset CreatedAt {get;set;}=DateTimeOffset.UtcNow;
}

// Experimental, single-patient PNG attachment. This is a DEMO-ONLY binary store:
// medical records/images must not be uploaded before an independent security review.
public sealed class SyntheticPatientImage {
    public Guid Id {get;set;}=Guid.NewGuid();
    [JsonIgnore]
    public string? TenantId {get;set;}
    [NotMapped]
    public Guid ClinicId {
        get=>Guid.TryParse(TenantId,out var value)?value:Guid.Empty;
        set=>TenantId=value==Guid.Empty?string.Empty:value.ToString("D");
    }
    public Guid PatientId {get;set;}
    public Guid AuthorId {get;set;}
    public Guid OperationId {get;set;}
    public string Caption {get;set;}="";
    public string MimeType {get;set;}="image/png";
    public string Sha256Hex {get;set;}="";
    public byte[] PngBytes {get;set;}=[];
    public int ByteLength {get;set;}
    public DateTimeOffset CreatedAt {get;set;}=DateTimeOffset.UtcNow;
}

public sealed class MedicationRequest {
    public Guid Id {get;set;}=Guid.NewGuid();
    [JsonIgnore]
    public string? TenantId {get;set;}
    [NotMapped]
    public Guid ClinicId {
        get=>Guid.TryParse(TenantId,out var value)?value:Guid.Empty;
        set=>TenantId=value==Guid.Empty?string.Empty:value.ToString("D");
    }
    public Guid PatientId {get;set;}
    public Guid PrescriberId {get;set;}
    public Guid OperationId {get;set;}
    public string? MedicationCode {get;set;}
    public string MedicationName {get;set;}="";
    public string Strength {get;set;}="";
    public string Form {get;set;}="";
    public string Dose {get;set;}="";
    public string Route {get;set;}="";
    public string Frequency {get;set;}="";
    public int DurationDays {get;set;}
    public decimal Quantity {get;set;}
    public string QuantityUnit {get;set;}="";
    public int RefillsAllowed {get;set;}
    public string Instructions {get;set;}="";
    public string Intent {get;set;}="order";
    public string Priority {get;set;}="routine";
    public bool SubstitutionAllowed {get;set;}
    public string Status {get;set;}="draft";
    public string? StatusReason {get;set;}
    public DateTimeOffset AuthoredAt {get;set;}=DateTimeOffset.UtcNow;
    public DateTimeOffset? ValidUntil {get;set;}
    public DateTimeOffset? SignedAt {get;set;}
    public int Version {get;set;}=1;
    public DateTimeOffset CreatedAt {get;set;}=DateTimeOffset.UtcNow;
    public DateTimeOffset UpdatedAt {get;set;}=DateTimeOffset.UtcNow;
}


public sealed class DentalDb(IMultiTenantContextAccessor multiTenantContextAccessor, DbContextOptions<DentalDb> options):MultiTenantDbContext(multiTenantContextAccessor,options) {
    private static readonly ValueConverter<string, Guid> ClinicIdValueConverter = new(
        value => Guid.Parse(value), value => value.ToString("D"));
    public DbSet<Clinic> Clinics=>Set<Clinic>();
    public DbSet<PlatformAdmin> PlatformAdmins=>Set<PlatformAdmin>();
    public DbSet<PlatformAuditEvent> PlatformAuditEvents=>Set<PlatformAuditEvent>();
    public DbSet<SubscriptionPlan> SubscriptionPlans=>Set<SubscriptionPlan>();
    public DbSet<ClinicSubscription> ClinicSubscriptions=>Set<ClinicSubscription>();
    public DbSet<StaffUser> Staff=>Set<StaffUser>();
    public DbSet<Patient> Patients=>Set<Patient>();
    public DbSet<Visit> Visits=>Set<Visit>();
    public DbSet<LabCase> LabCases=>Set<LabCase>();
    public DbSet<SyntheticPatientImage> SyntheticPatientImages=>Set<SyntheticPatientImage>();
    public DbSet<Appointment> Appointments=>Set<Appointment>();
    public DbSet<DentalChair> DentalChairs=>Set<DentalChair>();
    public DbSet<Invoice> Invoices=>Set<Invoice>();
    public DbSet<Payment> Payments=>Set<Payment>();
    public DbSet<FiscalPeriod> FiscalPeriods=>Set<FiscalPeriod>();
    public DbSet<LedgerAccount> LedgerAccounts=>Set<LedgerAccount>();
    public DbSet<JournalEntry> JournalEntries=>Set<JournalEntry>();
    public DbSet<JournalLine> JournalLines=>Set<JournalLine>();
    public DbSet<TrustedDevice> TrustedDevices=>Set<TrustedDevice>();
    public DbSet<SyncOperationReceipt> SyncOperationReceipts=>Set<SyncOperationReceipt>();
    public DbSet<AuditEvent> Audit=>Set<AuditEvent>();
    public DbSet<MedicalAlert> MedicalAlerts=>Set<MedicalAlert>();
    public DbSet<ToothFinding> ToothFindings=>Set<ToothFinding>();
    public DbSet<TreatmentPlanItem> TreatmentPlanItems=>Set<TreatmentPlanItem>();
    public DbSet<MedicationRequest> MedicationRequests=>Set<MedicationRequest>();
    protected override void OnModelCreating(ModelBuilder b) {
        base.OnModelCreating(b);
        b.Entity<Clinic>().HasKey(x=>x.Id);
        b.Entity<Clinic>().IsNotMultiTenant();
        b.Entity<Clinic>().Property(x=>x.Name).HasMaxLength(160).IsRequired();
        b.Entity<Clinic>().Property(x=>x.Status).HasMaxLength(16).IsRequired();
        b.Entity<Clinic>().Property(x=>x.SuspensionReason).HasMaxLength(300);
        b.Entity<Clinic>().Property(x=>x.Version).IsConcurrencyToken();

        b.Entity<PlatformAdmin>().HasKey(x=>x.Id);
        b.Entity<PlatformAdmin>().IsNotMultiTenant();
        b.Entity<PlatformAdmin>().Property(x=>x.DisplayName).HasMaxLength(160).IsRequired();
        b.Entity<PlatformAdmin>().Property(x=>x.EmailNormalized).HasMaxLength(254).IsRequired();
        b.Entity<PlatformAdmin>().Property(x=>x.PasswordHash).HasMaxLength(512).IsRequired();
        b.Entity<PlatformAdmin>().HasIndex(x=>x.EmailNormalized).IsUnique();

        b.Entity<PlatformAuditEvent>().HasKey(x=>x.Id);
        b.Entity<PlatformAuditEvent>().IsNotMultiTenant();
        b.Entity<PlatformAuditEvent>().Property(x=>x.Action).HasMaxLength(80).IsRequired();
        b.Entity<PlatformAuditEvent>().Property(x=>x.Reason).HasMaxLength(300).IsRequired();
        b.Entity<PlatformAuditEvent>().HasIndex(x=>new{x.Timestamp,x.Id});

        b.Entity<SubscriptionPlan>().HasKey(x=>x.Id);
        b.Entity<SubscriptionPlan>().IsNotMultiTenant();
        b.Entity<SubscriptionPlan>().ToTable(t =>
        {
            t.HasCheckConstraint("CK_SubscriptionPlans_Code_Format",
                "char_length(\"Code\") BETWEEN 2 AND 32 AND left(\"Code\", 1) ~ '^[a-z]' AND regexp_replace(\"Code\", '[a-z0-9-]', '', 'g') = '' AND \"Code\" NOT LIKE '%--%' AND \"Code\" NOT LIKE '%-'");
            t.HasCheckConstraint("CK_SubscriptionPlans_Name_NotBlank",
                "char_length(btrim(\"Name\")) BETWEEN 1 AND 120");
            t.HasCheckConstraint("CK_SubscriptionPlans_MonthlyPriceMru_Range",
                "\"MonthlyPriceMru\" BETWEEN 0 AND 100000000");
            t.HasCheckConstraint("CK_SubscriptionPlans_MaxUsers_Range",
                "\"MaxUsers\" BETWEEN 1 AND 500");
        });
        b.Entity<SubscriptionPlan>().Property(x=>x.Code).HasMaxLength(32).IsRequired();
        b.Entity<SubscriptionPlan>().Property(x=>x.Name).HasMaxLength(120).IsRequired();
        b.Entity<SubscriptionPlan>().Property(x=>x.Description).HasMaxLength(500);
        b.Entity<SubscriptionPlan>().Property(x=>x.MonthlyPriceMru).HasPrecision(18,2);
        b.Entity<SubscriptionPlan>().HasIndex(x=>x.Code).IsUnique();

        b.Entity<ClinicSubscription>().HasKey(x=>x.Id);
        b.Entity<ClinicSubscription>().IsNotMultiTenant();
        b.Entity<ClinicSubscription>().ToTable(t =>
        {
            t.HasCheckConstraint("CK_ClinicSubscriptions_Status",
                "\"Status\" IN ('trial','active','past_due','cancelled','expired','replaced')");
            t.HasCheckConstraint("CK_ClinicSubscriptions_MonthlyPriceMru_Range",
                "\"MonthlyPriceMru\" BETWEEN 0 AND 100000000");
            t.HasCheckConstraint("CK_ClinicSubscriptions_MaxUsers_Range",
                "\"MaxUsers\" BETWEEN 1 AND 500");
            t.HasCheckConstraint("CK_ClinicSubscriptions_EndsAt_AfterStartsAt",
                "\"EndsAt\" IS NULL OR \"EndsAt\" > \"StartsAt\"");
            t.HasCheckConstraint("CK_ClinicSubscriptions_TrialEndsAt_AfterStartsAt",
                "\"TrialEndsAt\" IS NULL OR \"TrialEndsAt\" > \"StartsAt\"");
            t.HasCheckConstraint("CK_ClinicSubscriptions_TrialRequiresEnd",
                "\"Status\" <> 'trial' OR \"TrialEndsAt\" IS NOT NULL");
            t.HasCheckConstraint("CK_ClinicSubscriptions_EndsAt_AfterTrialEndsAt",
                "\"EndsAt\" IS NULL OR \"TrialEndsAt\" IS NULL OR \"EndsAt\" >= \"TrialEndsAt\"");
            t.HasCheckConstraint("CK_ClinicSubscriptions_CurrentStatus",
                "NOT \"IsCurrent\" OR \"Status\" NOT IN ('cancelled','expired','replaced')");
        });
        b.Entity<ClinicSubscription>().Property(x=>x.Status).HasMaxLength(16).IsRequired();
        b.Entity<ClinicSubscription>().Property(x=>x.MonthlyPriceMru).HasPrecision(18,2);
        b.Entity<ClinicSubscription>().HasIndex(x=>x.ClinicId).HasDatabaseName("IX_ClinicSubscriptions_ClinicId_Current").HasFilter("\"IsCurrent\" = TRUE").IsUnique();
        b.Entity<ClinicSubscription>().HasIndex(x=>new{x.Status,x.IsCurrent,x.UpdatedAt});
        b.Entity<ClinicSubscription>().HasOne<Clinic>().WithMany().HasForeignKey(x=>x.ClinicId).OnDelete(DeleteBehavior.Restrict).HasConstraintName("FK_ClinicSubscriptions_Clinics_ClinicId");
        b.Entity<ClinicSubscription>().HasOne<SubscriptionPlan>().WithMany().HasForeignKey(x=>x.PlanId).OnDelete(DeleteBehavior.Restrict).HasConstraintName("FK_ClinicSubscriptions_SubscriptionPlans_PlanId");

        // Keep the established PostgreSQL column name (ClinicId) while Finbuckle
        // enforces its TenantId property and request-scoped global query filter.
        b.Entity<StaffUser>().Property(x=>x.TenantId).HasConversion(ClinicIdValueConverter).HasColumnName("ClinicId").HasColumnType("uuid");
        b.Entity<StaffUser>().IsMultiTenant();
        b.Entity<Patient>().Property(x=>x.TenantId).HasConversion(ClinicIdValueConverter).HasColumnName("ClinicId").HasColumnType("uuid");
        b.Entity<Patient>().IsMultiTenant();
        b.Entity<Visit>().Property(x=>x.TenantId).HasConversion(ClinicIdValueConverter).HasColumnName("ClinicId").HasColumnType("uuid");
        b.Entity<Visit>().IsMultiTenant();
        b.Entity<DentalChair>().Property(x=>x.TenantId).HasConversion(ClinicIdValueConverter).HasColumnName("ClinicId").HasColumnType("uuid");
        b.Entity<DentalChair>().IsMultiTenant();
        b.Entity<Appointment>().Property(x=>x.TenantId).HasConversion(ClinicIdValueConverter).HasColumnName("ClinicId").HasColumnType("uuid");
        b.Entity<Appointment>().IsMultiTenant();
        b.Entity<Invoice>().Property(x=>x.TenantId).HasConversion(ClinicIdValueConverter).HasColumnName("ClinicId").HasColumnType("uuid");
        b.Entity<Invoice>().IsMultiTenant();
        b.Entity<Payment>().Property(x=>x.TenantId).HasConversion(ClinicIdValueConverter).HasColumnName("ClinicId").HasColumnType("uuid");
        b.Entity<Payment>().IsMultiTenant();
        b.Entity<FiscalPeriod>().Property(x=>x.TenantId).HasConversion(ClinicIdValueConverter).HasColumnName("ClinicId").HasColumnType("uuid");
        b.Entity<FiscalPeriod>().IsMultiTenant();
        b.Entity<LedgerAccount>().Property(x=>x.TenantId).HasConversion(ClinicIdValueConverter).HasColumnName("ClinicId").HasColumnType("uuid");
        b.Entity<LedgerAccount>().IsMultiTenant();
        b.Entity<JournalEntry>().Property(x=>x.TenantId).HasConversion(ClinicIdValueConverter).HasColumnName("ClinicId").HasColumnType("uuid");
        b.Entity<JournalEntry>().IsMultiTenant();
        b.Entity<JournalLine>().Property(x=>x.TenantId).HasConversion(ClinicIdValueConverter).HasColumnName("ClinicId").HasColumnType("uuid");
        b.Entity<JournalLine>().IsMultiTenant();
        b.Entity<TrustedDevice>().Property(x=>x.TenantId).HasConversion(ClinicIdValueConverter).HasColumnName("ClinicId").HasColumnType("uuid");
        b.Entity<TrustedDevice>().IsMultiTenant();
        b.Entity<SyncOperationReceipt>().Property(x=>x.TenantId).HasConversion(ClinicIdValueConverter).HasColumnName("ClinicId").HasColumnType("uuid");
        b.Entity<SyncOperationReceipt>().IsMultiTenant();
        b.Entity<AuditEvent>().Property(x=>x.TenantId).HasConversion(ClinicIdValueConverter).HasColumnName("ClinicId").HasColumnType("uuid");
        b.Entity<AuditEvent>().IsMultiTenant();
        b.Entity<MedicalAlert>().Property(x=>x.TenantId).HasConversion(ClinicIdValueConverter).HasColumnName("ClinicId").HasColumnType("uuid");
        b.Entity<MedicalAlert>().IsMultiTenant();
        b.Entity<ToothFinding>().Property(x=>x.TenantId).HasConversion(ClinicIdValueConverter).HasColumnName("ClinicId").HasColumnType("uuid");
        b.Entity<ToothFinding>().IsMultiTenant();
        b.Entity<TreatmentPlanItem>().Property(x=>x.TenantId).HasConversion(ClinicIdValueConverter).HasColumnName("ClinicId").HasColumnType("uuid");
        b.Entity<TreatmentPlanItem>().IsMultiTenant();
        b.Entity<MedicationRequest>().Property(x=>x.TenantId).HasConversion(ClinicIdValueConverter).HasColumnName("ClinicId").HasColumnType("uuid");
        b.Entity<MedicationRequest>().IsMultiTenant();
        b.Entity<LabCase>().Property(x=>x.TenantId).HasConversion(ClinicIdValueConverter).HasColumnName("ClinicId").HasColumnType("uuid");
        b.Entity<LabCase>().IsMultiTenant();
        b.Entity<SyntheticPatientImage>().Property(x=>x.TenantId).HasConversion(ClinicIdValueConverter).HasColumnName("ClinicId").HasColumnType("uuid");
        b.Entity<SyntheticPatientImage>().IsMultiTenant();
        b.Entity<StaffUser>().HasKey(x=>x.Id);
        b.Entity<StaffUser>().HasIndex(x=>x.EmailNormalized).IsUnique();
        b.Entity<StaffUser>().HasIndex(x=>new{x.TenantId,x.Role});
        b.Entity<Patient>().HasKey(x=>x.Id);
        b.Entity<Patient>().HasIndex(x=>new{x.TenantId,x.OperationId}).IsUnique();
        b.Entity<Patient>().HasIndex(x=>new{x.TenantId,x.UpdatedAt});
        b.Entity<Patient>().Property(x=>x.Version).IsConcurrencyToken();
        b.Entity<Visit>().HasKey(x=>x.Id);
        b.Entity<Visit>().HasIndex(x=>new{x.TenantId,x.PatientId});
        b.Entity<Visit>().Property(x=>x.ClinicalNote).HasMaxLength(4000);
        b.Entity<DentalChair>().HasKey(x=>x.Id);
        b.Entity<DentalChair>().HasIndex(x=>new{x.TenantId,x.Name}).IsUnique();
        b.Entity<DentalChair>().Property(x=>x.Name).HasMaxLength(80).IsRequired();
        b.Entity<Appointment>().HasKey(x=>x.Id);
        b.Entity<Appointment>().HasIndex(x=>new{x.TenantId,x.StartsAt});
        b.Entity<Appointment>().HasIndex(x=>new{x.TenantId,x.Status,x.CheckedInAt}).HasDatabaseName("IX_Appointments_ClinicId_Status_CheckedInAt");
        b.Entity<Appointment>().HasIndex(x=>new{x.TenantId,x.OperationId}).IsUnique();
        b.Entity<Appointment>().HasIndex(x=>new{x.TenantId,x.PatientId,x.StartsAt,x.EndsAt});
        b.Entity<Appointment>().HasIndex(x=>new{x.TenantId,x.DentistId,x.StartsAt,x.EndsAt});
        b.Entity<Appointment>().HasIndex(x=>new{x.TenantId,x.ChairId,x.StartsAt,x.EndsAt});
        b.Entity<Appointment>().Property(x=>x.Status).HasMaxLength(20).IsRequired();
        b.Entity<Appointment>().Property(x=>x.Version).IsConcurrencyToken();
        b.Entity<Invoice>().HasKey(x=>x.Id);
        b.Entity<Invoice>().Property(x=>x.TotalMru).HasPrecision(18,2);
        b.Entity<Invoice>().Property(x=>x.CreatedAt).IsRequired();
        b.Entity<Invoice>().HasIndex(x=>new{x.TenantId,x.PatientId});
        b.Entity<Invoice>().HasIndex(x=>new{x.TenantId,x.OperationId}).IsUnique();
        b.Entity<Payment>().HasKey(x=>x.Id);
        b.Entity<Payment>().Property(x=>x.AmountMru).HasPrecision(18,2);
        b.Entity<Payment>().Property(x=>x.CreatedAt).IsRequired();
        b.Entity<Payment>().HasIndex(x=>new{x.TenantId,x.OperationId}).IsUnique();
        b.Entity<Payment>().HasIndex(x=>new{x.TenantId,x.InvoiceId});
        b.Entity<FiscalPeriod>().HasKey(x=>x.Id);
        b.Entity<FiscalPeriod>().HasIndex(x=>new{x.TenantId,x.Code}).HasDatabaseName("UX_FiscalPeriods_ClinicId_Code").IsUnique();
        b.Entity<FiscalPeriod>().Property(x=>x.Code).HasMaxLength(32).IsRequired();
        b.Entity<FiscalPeriod>().Property(x=>x.Status).HasMaxLength(16).IsRequired();
        b.Entity<FiscalPeriod>().Property(x=>x.Version).IsConcurrencyToken();
        b.Entity<FiscalPeriod>().ToTable(t=>{
            t.HasCheckConstraint("CK_FiscalPeriods_DateRange", "\"StartsOn\" <= \"EndsOn\"");
            t.HasCheckConstraint("CK_FiscalPeriods_Status", "\"Status\" IN ('open','closed')");
            t.HasCheckConstraint("CK_FiscalPeriods_ClosedState", "(\"Status\" = 'open' AND \"ClosedAt\" IS NULL AND \"ClosedBy\" IS NULL) OR (\"Status\" = 'closed' AND \"ClosedAt\" IS NOT NULL AND \"ClosedBy\" IS NOT NULL)");
            t.HasCheckConstraint("CK_FiscalPeriods_Version", "\"Version\" >= 1");
        });
        b.Entity<LedgerAccount>().HasKey(x=>x.Id);
        b.Entity<LedgerAccount>().HasIndex(x=>new{x.TenantId,x.Code}).HasDatabaseName("UX_LedgerAccounts_ClinicId_Code").IsUnique();
        b.Entity<LedgerAccount>().HasIndex(x=>new{x.TenantId,x.ParentAccountId}).HasDatabaseName("IX_LedgerAccounts_ClinicId_ParentAccountId");
        b.Entity<LedgerAccount>().Property(x=>x.Code).HasMaxLength(24).IsRequired();
        b.Entity<LedgerAccount>().Property(x=>x.Name).HasMaxLength(160).IsRequired();
        b.Entity<LedgerAccount>().Property(x=>x.Description).HasMaxLength(300);
        b.Entity<LedgerAccount>().Property(x=>x.NormalBalance).HasMaxLength(8).IsRequired();
        b.Entity<LedgerAccount>().Property(x=>x.PcmVersion).HasMaxLength(24).IsRequired();
        b.Entity<LedgerAccount>().ToTable(t=>{
            t.HasCheckConstraint("CK_LedgerAccounts_AccountClass", "\"AccountClass\" BETWEEN 0 AND 9");
            t.HasCheckConstraint("CK_LedgerAccounts_NormalBalance", "\"NormalBalance\" IN ('debit','credit')");
            t.HasCheckConstraint("CK_LedgerAccounts_Code", "char_length(btrim(\"Code\")) BETWEEN 1 AND 24");
            t.HasCheckConstraint("CK_LedgerAccounts_Name", "char_length(btrim(\"Name\")) BETWEEN 1 AND 160");
            t.HasCheckConstraint("CK_LedgerAccounts_PcmVersion", "char_length(btrim(\"PcmVersion\")) BETWEEN 1 AND 24");
        });
        b.Entity<JournalEntry>().HasKey(x=>x.Id);
        b.Entity<JournalEntry>().HasIndex(x=>new{x.TenantId,x.OperationId}).HasDatabaseName("UX_JournalEntries_ClinicId_OperationId").IsUnique();
        b.Entity<JournalEntry>().HasIndex(x=>new{x.TenantId,x.EntryNumber}).HasDatabaseName("UX_JournalEntries_ClinicId_EntryNumber").IsUnique();
        b.Entity<JournalEntry>().HasIndex(x=>new{x.TenantId,x.FiscalPeriodId,x.AccountingDate,x.Status}).HasDatabaseName("IX_JournalEntries_ClinicId_Period_Date_Status");
        b.Entity<JournalEntry>().HasIndex(x=>new{x.TenantId,x.ReversalOfId}).HasDatabaseName("UX_JournalEntries_ClinicId_ReversalOfId").IsUnique().HasFilter("\"ReversalOfId\" IS NOT NULL");
        b.Entity<JournalEntry>().Property(x=>x.EntryNumber).HasMaxLength(48).IsRequired();
        b.Entity<JournalEntry>().Property(x=>x.Description).HasMaxLength(300).IsRequired();
        b.Entity<JournalEntry>().Property(x=>x.SourceType).HasMaxLength(40).IsRequired();
        b.Entity<JournalEntry>().Property(x=>x.Status).HasMaxLength(16).IsRequired();
        b.Entity<JournalEntry>().Property(x=>x.Version).IsConcurrencyToken();
        b.Entity<JournalEntry>().ToTable(t=>{
            t.HasCheckConstraint("CK_JournalEntries_Status", "\"Status\" IN ('draft','posted')");
            t.HasCheckConstraint("CK_JournalEntries_PostedState", "(\"Status\" = 'draft' AND \"PostedAt\" IS NULL AND \"PostedBy\" IS NULL) OR (\"Status\" = 'posted' AND \"PostedAt\" IS NOT NULL AND \"PostedBy\" IS NOT NULL)");
            t.HasCheckConstraint("CK_JournalEntries_Description", "char_length(btrim(\"Description\")) BETWEEN 1 AND 300");
            t.HasCheckConstraint("CK_JournalEntries_EntryNumber", "char_length(btrim(\"EntryNumber\")) BETWEEN 1 AND 48");
            t.HasCheckConstraint("CK_JournalEntries_Version", "\"Version\" >= 1");
        });
        b.Entity<JournalLine>().HasKey(x=>x.Id);
        b.Entity<JournalLine>().HasIndex(x=>new{x.TenantId,x.JournalEntryId,x.LineNumber}).HasDatabaseName("UX_JournalLines_ClinicId_Entry_Line").IsUnique();
        b.Entity<JournalLine>().HasIndex(x=>new{x.TenantId,x.AccountId}).HasDatabaseName("IX_JournalLines_ClinicId_AccountId");
        b.Entity<JournalLine>().Property(x=>x.Description).HasMaxLength(300).IsRequired();
        b.Entity<JournalLine>().Property(x=>x.DebitMru).HasPrecision(18,2);
        b.Entity<JournalLine>().Property(x=>x.CreditMru).HasPrecision(18,2);
        b.Entity<JournalLine>().ToTable(t=>{
            t.HasCheckConstraint("CK_JournalLines_LineNumber", "\"LineNumber\" BETWEEN 1 AND 100");
            t.HasCheckConstraint("CK_JournalLines_Amounts", "(\"DebitMru\" > 0 AND \"CreditMru\" = 0) OR (\"CreditMru\" > 0 AND \"DebitMru\" = 0)");
            t.HasCheckConstraint("CK_JournalLines_Description", "char_length(btrim(\"Description\")) BETWEEN 1 AND 300");
        });
        b.Entity<TrustedDevice>().HasKey(x=>x.Id);
        b.Entity<TrustedDevice>().HasIndex(x=>new{x.TenantId,x.DeviceId})
            .HasDatabaseName("UX_TrustedDevices_ClinicId_DeviceId").IsUnique();
        b.Entity<TrustedDevice>().HasIndex(x=>new{x.TenantId,x.UserId,x.Active})
            .HasDatabaseName("IX_TrustedDevices_ClinicId_UserId_Active");
        b.Entity<TrustedDevice>().Property(x=>x.DeviceName).HasMaxLength(100).IsRequired();
        b.Entity<TrustedDevice>().Property(x=>x.SecretKeyVersion).HasMaxLength(16).IsRequired();
        b.Entity<TrustedDevice>().Property(x=>x.Version).IsConcurrencyToken();
        b.Entity<TrustedDevice>().ToTable(t =>
        {
            t.HasCheckConstraint("CK_TrustedDevices_DeviceId", "\"DeviceId\" <> '00000000-0000-0000-0000-000000000000'::uuid");
            t.HasCheckConstraint("CK_TrustedDevices_DeviceName", "char_length(btrim(\"DeviceName\")) BETWEEN 1 AND 100");
            t.HasCheckConstraint("CK_TrustedDevices_SecretKeyVersion",
                "char_length(\"SecretKeyVersion\") BETWEEN 2 AND 16 AND left(\"SecretKeyVersion\", 1) = 'v' AND substring(\"SecretKeyVersion\" from 2) ~ '^[1-9][0-9]{0,14}' AND regexp_replace(substring(\"SecretKeyVersion\" from 2), '[0-9]', '', 'g') = ''");
            t.HasCheckConstraint("CK_TrustedDevices_SecretEnvelope", "octet_length(\"SecretNonce\") = 12 AND octet_length(\"SecretCiphertext\") = 32 AND octet_length(\"SecretTag\") = 16");
            t.HasCheckConstraint("CK_TrustedDevices_Version", "\"Version\" >= 1 AND \"LastLeaseIssuedAtUnixSeconds\" >= 0");
            t.HasCheckConstraint("CK_TrustedDevices_ActiveRevocation", "(\"Active\" AND \"RevokedAt\" IS NULL) OR (NOT \"Active\" AND \"RevokedAt\" IS NOT NULL)");
        });
        b.Entity<SyncOperationReceipt>().HasKey(x=>x.Id);
        b.Entity<SyncOperationReceipt>().HasIndex(x=>new{x.TenantId,x.DeviceId,x.ClientId,x.ClientOperationId})
            .HasDatabaseName("UX_SyncOperationReceipts_Clinic_Device_Client_Operation").IsUnique();
        b.Entity<SyncOperationReceipt>().Property(x=>x.PayloadSha256).HasMaxLength(64).IsRequired();
        b.Entity<SyncOperationReceipt>().ToTable(t =>
        {
            t.HasCheckConstraint("CK_SyncOperationReceipts_OperationId", "\"ClientOperationId\" > 0");
            t.HasCheckConstraint("CK_SyncOperationReceipts_PayloadSha256",
                "char_length(\"PayloadSha256\") = 64 AND regexp_replace(\"PayloadSha256\", '[0-9A-F]', '', 'g') = ''");
        });
        b.Entity<MedicalAlert>().HasKey(x=>x.Id);
        b.Entity<MedicalAlert>().HasIndex(x=>new{x.TenantId,x.PatientId,x.Status});
        b.Entity<MedicalAlert>().HasIndex(x=>new{x.TenantId,x.OperationId}).IsUnique();
        b.Entity<MedicalAlert>().Property(x=>x.Category).HasMaxLength(32).IsRequired();
        b.Entity<MedicalAlert>().Property(x=>x.Name).HasMaxLength(200).IsRequired();
        b.Entity<MedicalAlert>().Property(x=>x.Details).HasMaxLength(1200);
        b.Entity<MedicalAlert>().Property(x=>x.Severity).HasMaxLength(16).IsRequired();
        b.Entity<MedicalAlert>().Property(x=>x.Status).HasMaxLength(16).IsRequired();
        b.Entity<MedicalAlert>().Property(x=>x.Version).IsConcurrencyToken();
        b.Entity<ToothFinding>().HasKey(x=>x.Id);
        b.Entity<ToothFinding>().HasIndex(x=>new{x.TenantId,x.OperationId}).IsUnique();
        b.Entity<ToothFinding>().HasIndex(x=>new{x.TenantId,x.PatientId,x.ToothFdi,x.RecordedAt});
        b.Entity<ToothFinding>().Property(x=>x.Surface).HasMaxLength(16);
        b.Entity<ToothFinding>().Property(x=>x.Condition).HasMaxLength(32);
        b.Entity<ToothFinding>().Property(x=>x.Note).HasMaxLength(1000);
        b.Entity<TreatmentPlanItem>().HasKey(x=>x.Id);
        b.Entity<TreatmentPlanItem>().HasIndex(x=>new{x.TenantId,x.OperationId}).IsUnique();
        b.Entity<TreatmentPlanItem>().HasIndex(x=>new{x.TenantId,x.PatientId,x.CreatedAt});
        b.Entity<TreatmentPlanItem>().HasIndex(x=>new{x.TenantId,x.InvoiceId}).HasDatabaseName("IX_TreatmentPlanItems_ClinicId_InvoiceId");
        b.Entity<TreatmentPlanItem>().Property(x=>x.ProcedureName).HasMaxLength(240);
        b.Entity<TreatmentPlanItem>().Property(x=>x.FeeMru).HasPrecision(18,2);
        b.Entity<TreatmentPlanItem>().Property(x=>x.Status).HasMaxLength(24);
        b.Entity<TreatmentPlanItem>().Property(x=>x.Version).IsConcurrencyToken();
        b.Entity<MedicationRequest>().HasKey(x=>x.Id);
        b.Entity<MedicationRequest>().HasIndex(x=>new{x.TenantId,x.Id}).HasDatabaseName("UX_MedicationRequests_ClinicId_Id").IsUnique();
        b.Entity<MedicationRequest>().HasIndex(x=>new{x.TenantId,x.OperationId}).HasDatabaseName("UX_MedicationRequests_ClinicId_OperationId").IsUnique();
        b.Entity<MedicationRequest>().HasIndex(x=>new{x.TenantId,x.PatientId,x.AuthoredAt}).HasDatabaseName("IX_MedicationRequests_ClinicId_PatientId_AuthoredAt");
        b.Entity<MedicationRequest>().HasIndex(x=>new{x.TenantId,x.Status,x.AuthoredAt}).HasDatabaseName("IX_MedicationRequests_ClinicId_Status_AuthoredAt");
        b.Entity<MedicationRequest>().HasIndex(x=>new{x.TenantId,x.PrescriberId}).HasDatabaseName("IX_MedicationRequests_ClinicId_PrescriberId");
        b.Entity<MedicationRequest>().Property(x=>x.MedicationCode).HasMaxLength(64);
        b.Entity<MedicationRequest>().Property(x=>x.MedicationName).HasMaxLength(200).IsRequired();
        b.Entity<MedicationRequest>().Property(x=>x.Strength).HasMaxLength(80).IsRequired();
        b.Entity<MedicationRequest>().Property(x=>x.Form).HasMaxLength(80).IsRequired();
        b.Entity<MedicationRequest>().Property(x=>x.Dose).HasMaxLength(120).IsRequired();
        b.Entity<MedicationRequest>().Property(x=>x.Route).HasMaxLength(80).IsRequired();
        b.Entity<MedicationRequest>().Property(x=>x.Frequency).HasMaxLength(120).IsRequired();
        b.Entity<MedicationRequest>().Property(x=>x.Quantity).HasPrecision(12,3);
        b.Entity<MedicationRequest>().Property(x=>x.QuantityUnit).HasMaxLength(24).IsRequired();
        b.Entity<MedicationRequest>().Property(x=>x.Instructions).HasMaxLength(1000).IsRequired();
        b.Entity<MedicationRequest>().Property(x=>x.Intent).HasMaxLength(24).IsRequired();
        b.Entity<MedicationRequest>().Property(x=>x.Priority).HasMaxLength(16).IsRequired();
        b.Entity<MedicationRequest>().Property(x=>x.Status).HasMaxLength(24).IsRequired();
        b.Entity<MedicationRequest>().Property(x=>x.StatusReason).HasMaxLength(500);
        b.Entity<MedicationRequest>().Property(x=>x.Version).IsConcurrencyToken();
        b.Entity<MedicationRequest>().ToTable(t =>
        {
            t.HasCheckConstraint("CK_MedicationRequests_ClinicId",
                "\"ClinicId\" <> '00000000-0000-0000-0000-000000000000'::uuid");
            t.HasCheckConstraint("CK_MedicationRequests_Intent",
                "\"Intent\" = 'order'");
            t.HasCheckConstraint("CK_MedicationRequests_RequiredText",
                "char_length(btrim(\"MedicationName\")) BETWEEN 1 AND 200 AND char_length(btrim(\"Strength\")) BETWEEN 1 AND 80 AND char_length(btrim(\"Form\")) BETWEEN 1 AND 80 AND char_length(btrim(\"Dose\")) BETWEEN 1 AND 120 AND char_length(btrim(\"Route\")) BETWEEN 1 AND 80 AND char_length(btrim(\"Frequency\")) BETWEEN 1 AND 120 AND char_length(btrim(\"QuantityUnit\")) BETWEEN 1 AND 24");
            t.HasCheckConstraint("CK_MedicationRequests_Status", "\"Status\" IN ('draft','active','on_hold','cancelled','completed','entered_in_error')");
            t.HasCheckConstraint("CK_MedicationRequests_DurationDays", "\"DurationDays\" BETWEEN 1 AND 365");
            t.HasCheckConstraint("CK_MedicationRequests_Quantity", "\"Quantity\" > 0 AND \"Quantity\" <= 10000");
            t.HasCheckConstraint("CK_MedicationRequests_RefillsAllowed", "\"RefillsAllowed\" BETWEEN 0 AND 12");
            t.HasCheckConstraint("CK_MedicationRequests_Priority", "\"Priority\" IN ('routine','urgent','asap')");
            t.HasCheckConstraint("CK_MedicationRequests_ValidUntil", "\"ValidUntil\" IS NULL OR \"ValidUntil\" > \"AuthoredAt\"");
            t.HasCheckConstraint("CK_MedicationRequests_SignatureState", "(\"Status\" <> 'draft' OR \"SignedAt\" IS NULL) AND (\"Status\" NOT IN ('active','completed') OR \"SignedAt\" IS NOT NULL)");
            t.HasCheckConstraint("CK_MedicationRequests_Version", "\"Version\" >= 1");
        });
        b.Entity<LabCase>().HasKey(x=>x.Id);
        b.Entity<LabCase>().HasIndex(x=>new{x.TenantId,x.OperationId}).IsUnique();
        b.Entity<LabCase>().HasIndex(x=>new{x.TenantId,x.PatientId,x.CreatedAt});
        b.Entity<LabCase>().HasIndex(x=>new{x.TenantId,x.Status,x.DueAt});
        b.Entity<LabCase>().Property(x=>x.LabName).HasMaxLength(160).IsRequired();
        b.Entity<LabCase>().Property(x=>x.CaseType).HasMaxLength(120).IsRequired();
        b.Entity<LabCase>().Property(x=>x.Shade).HasMaxLength(40);
        b.Entity<LabCase>().Property(x=>x.Note).HasMaxLength(1000);
        b.Entity<LabCase>().Property(x=>x.FeeMru).HasPrecision(18,2);
        b.Entity<LabCase>().Property(x=>x.Status).HasMaxLength(16).IsRequired();
        b.Entity<LabCase>().Property(x=>x.Version).IsConcurrencyToken();
        b.Entity<SyntheticPatientImage>().HasKey(x=>x.Id);
        b.Entity<SyntheticPatientImage>().HasIndex(x=>new{x.TenantId,x.OperationId}).IsUnique();
        b.Entity<SyntheticPatientImage>().HasIndex(x=>new{x.TenantId,x.PatientId,x.CreatedAt});
        b.Entity<SyntheticPatientImage>().Property(x=>x.Caption).HasMaxLength(120);
        b.Entity<SyntheticPatientImage>().Property(x=>x.MimeType).HasMaxLength(20);
        b.Entity<SyntheticPatientImage>().Property(x=>x.Sha256Hex).HasMaxLength(64).IsRequired();
        b.Entity<AuditEvent>().HasKey(x=>x.Id);
        b.Entity<AuditEvent>().HasIndex(x=>new{x.TenantId,x.Timestamp});
    }
}
