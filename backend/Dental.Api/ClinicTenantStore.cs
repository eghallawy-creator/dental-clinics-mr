using Finbuckle.MultiTenant.Abstractions;
using Finbuckle.MultiTenant.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore;

namespace Dental.Api;

/// <summary>
/// Read-only Finbuckle 10.x store backed by the existing Clinic directory.
/// The identifier is a canonical GUID string from the signed JWT claim.
/// </summary>
public sealed class ClinicTenantStore(DbContextOptions<DentalDb> options)
    : IMultiTenantStore<TenantInfo>
{
    private static readonly TenantInfo DirectoryTenant = new()
    {
        Id = "dental-system-directory",
        Identifier = "dental-system-directory",
        Name = "Clinic directory lookup"
    };

    private DentalDb OpenDirectoryContext() =>
        MultiTenantDbContext.Create<DentalDb, TenantInfo>(DirectoryTenant, options);

    private static TenantInfo PlatformTenantInfo() => new()
    {
        Id = Security.PlatformTenantId,
        Identifier = Security.PlatformTenantId,
        Name = "Platform control plane"
    };

    public async Task<TenantInfo?> GetByIdentifierAsync(string identifier)
    {
        if (string.Equals(identifier, Security.PlatformTenantId, StringComparison.Ordinal))
            return PlatformTenantInfo();
        if (!Guid.TryParse(identifier, out var id) || id == Guid.Empty)
            return null;
        return await GetAsync(id.ToString("D"));
    }

    public async Task<TenantInfo?> GetAsync(string id)
    {
        if (string.Equals(id, Security.PlatformTenantId, StringComparison.Ordinal))
            return PlatformTenantInfo();
        if (!Guid.TryParse(id, out var clinicId) || clinicId == Guid.Empty)
            return null;

        await using var db = OpenDirectoryContext();
        var clinic = await db.Clinics.AsNoTracking()
            .Where(x => x.Id == clinicId)
            .Select(x => new { x.Id, x.Name })
            .SingleOrDefaultAsync();

        return clinic is null
            ? null
            : new TenantInfo
            {
                Id = clinic.Id.ToString("D"),
                Identifier = clinic.Id.ToString("D"),
                Name = clinic.Name
            };
    }

    public async Task<IEnumerable<TenantInfo>> GetAllAsync()
    {
        await using var db = OpenDirectoryContext();
        var clinics = await db.Clinics.AsNoTracking()
            .OrderBy(x => x.CreatedAt)
            .Select(x => new { x.Id, x.Name })
            .ToListAsync();

        return clinics.Select(x => new TenantInfo
        {
            Id = x.Id.ToString("D"),
            Identifier = x.Id.ToString("D"),
            Name = x.Name
        }).ToArray();
    }

    public async Task<IEnumerable<TenantInfo>> GetAllAsync(int take, int skip)
    {
        if (take < 0 || skip < 0)
            throw new ArgumentOutOfRangeException(take < 0 ? nameof(take) : nameof(skip));

        await using var db = OpenDirectoryContext();
        var clinics = await db.Clinics.AsNoTracking()
            .OrderBy(x => x.CreatedAt)
            .Skip(skip)
            .Take(take)
            .Select(x => new { x.Id, x.Name })
            .ToListAsync();

        return clinics.Select(x => new TenantInfo
        {
            Id = x.Id.ToString("D"),
            Identifier = x.Id.ToString("D"),
            Name = x.Name
        }).ToArray();
    }

    // Clinic lifecycle is owned by the Clinic domain/service. This request-time
    // resolver is intentionally read-only and cannot create, rename or delete tenants.
    public Task<bool> AddAsync(TenantInfo tenantInfo) => Task.FromResult(false);
    public Task<bool> UpdateAsync(TenantInfo tenantInfo) => Task.FromResult(false);
    public Task<bool> RemoveAsync(string identifier) => Task.FromResult(false);
}
