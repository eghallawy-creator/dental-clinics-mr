using System.ComponentModel.DataAnnotations.Schema;
using System.Text.Json.Serialization;
using Finbuckle.MultiTenant.EntityFrameworkCore.Extensions;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Storage.ValueConversion;

namespace Dental.Api;

// Append-only contra entries: a refund never edits or deletes its original payment.
public sealed class PaymentRefund
{
    public Guid Id { get; set; } = Guid.NewGuid();
    [JsonIgnore] public string? TenantId { get; set; }
    [NotMapped] public Guid ClinicId
    {
        get => Guid.TryParse(TenantId, out var value) ? value : Guid.Empty;
        set => TenantId = value == Guid.Empty ? string.Empty : value.ToString("D");
    }
    public Guid PaymentId { get; set; }
    public Guid OperationId { get; set; }
    public decimal AmountMru { get; set; }
    // Controlled financial code; never a patient name or diagnosis.
    public string ReasonCode { get; set; } = "";
    public Guid ActorId { get; set; }
    public DateTimeOffset CreatedAt { get; set; } = DateTimeOffset.UtcNow;
}

public static class BillingLedgerModelConfiguration
{
    public static void ConfigureBillingLedger(this ModelBuilder b)
    {
        var conversion = new ValueConverter<string?, Guid>(
            value => Guid.Parse(value!), value => value.ToString("D"));
        b.Entity<PaymentRefund>().ToTable("PaymentRefunds", table =>
        {
            table.HasCheckConstraint("CK_PaymentRefunds_AmountMru",
                "\"AmountMru\" > 0 AND \"AmountMru\" <= 100000000");
            table.HasCheckConstraint("CK_PaymentRefunds_ReasonCode",
                "\"ReasonCode\" IN ('duplicate_payment','service_cancelled','billing_correction','patient_request')");
        });
        b.Entity<PaymentRefund>().HasKey(x => x.Id);
        b.Entity<PaymentRefund>().Property(x => x.TenantId).HasConversion(conversion)
            .HasColumnName("ClinicId").HasColumnType("uuid");
        b.Entity<PaymentRefund>().IsMultiTenant();
        b.Entity<PaymentRefund>().Property(x => x.AmountMru).HasPrecision(18, 2);
        b.Entity<PaymentRefund>().Property(x => x.ReasonCode).HasMaxLength(32).IsRequired();
        b.Entity<PaymentRefund>().HasIndex(x => new { x.TenantId, x.OperationId }).IsUnique();
        b.Entity<PaymentRefund>().HasIndex(x => new { x.TenantId, x.PaymentId });
        b.Entity<PaymentRefund>().HasOne<Payment>().WithMany()
            .HasForeignKey(x => new { x.TenantId, x.PaymentId })
            .HasPrincipalKey(x => new { x.TenantId, x.Id })
            .OnDelete(DeleteBehavior.Restrict);
    }
}
