using System.ComponentModel.DataAnnotations.Schema;
using System.Text.Json.Serialization;
using Finbuckle.MultiTenant.EntityFrameworkCore.Extensions;
using Microsoft.EntityFrameworkCore;

namespace Dental.Api;

public sealed class TrustedDevice
{
    public Guid Id { get; set; } = Guid.NewGuid();
    [JsonIgnore] public string? TenantId { get; set; }
    [NotMapped] public Guid ClinicId
    {
        get => Guid.TryParse(TenantId, out var id) ? id : Guid.Empty;
        set => TenantId = value.ToString("D");
    }
    public Guid UserId { get; set; }
    public Guid DeviceId { get; set; }
    public string DeviceName { get; set; } = "";
    [JsonIgnore] public string SecretKeyVersion { get; set; } = "";
    [JsonIgnore] public byte[] SecretNonce { get; set; } = [];
    [JsonIgnore] public byte[] SecretCiphertext { get; set; } = [];
    [JsonIgnore] public byte[] SecretTag { get; set; } = [];
    public bool Active { get; set; } = true;
    public int Version { get; set; } = 1;
    public long LastLeaseIssuedAtUnixSeconds { get; set; }
    public DateTimeOffset CreatedAt { get; set; } = DateTimeOffset.UtcNow;
    public DateTimeOffset LastSeenAt { get; set; } = DateTimeOffset.UtcNow;
    public DateTimeOffset? RevokedAt { get; set; }
}

public sealed class SyncOperationReceipt
{
    public Guid Id { get; set; } = Guid.NewGuid();
    [JsonIgnore] public string? TenantId { get; set; }
    [NotMapped] public Guid ClinicId
    {
        get => Guid.TryParse(TenantId, out var id) ? id : Guid.Empty;
        set => TenantId = value.ToString("D");
    }
    public Guid DeviceId { get; set; }
    public Guid ClientId { get; set; }
    public int ClientOperationId { get; set; }
    // Stable operation identity across device restores and queue replays.
    public Guid OperationId { get; set; }
    public string PayloadSha256 { get; set; } = "";
    public DateTimeOffset CreatedAt { get; set; } = DateTimeOffset.UtcNow;
}

public sealed partial class DentalDb
{
    public DbSet<TrustedDevice> TrustedDevices => Set<TrustedDevice>();
    public DbSet<SyncOperationReceipt> SyncOperationReceipts => Set<SyncOperationReceipt>();

    private static void ConfigureDeviceModels(ModelBuilder b)
    {
        var devices = b.Entity<TrustedDevice>();
        devices.HasKey(x => x.Id);
        devices.Property(x => x.TenantId).HasConversion(ClinicIdValueConverter)
            .HasColumnName("ClinicId").HasColumnType("uuid");
        devices.IsMultiTenant();
        devices.Property(x => x.DeviceName).HasMaxLength(100).IsRequired();
        devices.Property(x => x.SecretKeyVersion).HasMaxLength(16).IsRequired();
        devices.Property(x => x.Version).IsConcurrencyToken();
        devices.HasIndex(x => new { x.TenantId, x.DeviceId }).IsUnique();
        devices.HasIndex(x => new { x.TenantId, x.UserId, x.Active });
        b.Entity<StaffUser>().HasAlternateKey(x => new { x.TenantId, x.Id });
        devices.HasOne<StaffUser>().WithMany()
            .HasForeignKey(x => new { x.TenantId, x.UserId })
            .HasPrincipalKey(x => new { x.TenantId, x.Id }).OnDelete(DeleteBehavior.Restrict);

        var receipts = b.Entity<SyncOperationReceipt>();
        receipts.HasKey(x => x.Id);
        receipts.Property(x => x.TenantId).HasConversion(ClinicIdValueConverter)
            .HasColumnName("ClinicId").HasColumnType("uuid");
        receipts.IsMultiTenant();
        receipts.Property(x => x.PayloadSha256).HasMaxLength(64).IsRequired();
        receipts.HasIndex(x => new { x.TenantId, x.DeviceId, x.ClientId, x.ClientOperationId }).IsUnique();
        receipts.HasIndex(x => new { x.TenantId, x.OperationId }).IsUnique()
            .HasDatabaseName("IX_SyncOperationReceipts_ClinicId_OperationId");
        devices.HasAlternateKey(x => new { x.TenantId, x.DeviceId });
        receipts.HasOne<TrustedDevice>().WithMany()
            .HasForeignKey(x => new { x.TenantId, x.DeviceId })
            .HasPrincipalKey(x => new { x.TenantId, x.DeviceId }).OnDelete(DeleteBehavior.Restrict);
    }
}
