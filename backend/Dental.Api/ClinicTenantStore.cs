using Finbuckle.MultiTenant.Abstractions;
using Microsoft.EntityFrameworkCore;

namespace Dental.Api;

/// <summary>
/// Read-only Finbuckle store backed by the existing Clinic directory table.
/// It resolves only a clinic ID already present in PostgreSQL; clients cannot
/// select a tenant by sending an arbitrary header, query parameter or URL path.
/// </summary>
public sealed class ClinicTenantStore(DbContextOptions<DentalDb> options)
    : IMultiTenantStore<TenantInfo<Guid>, Guid>
{
    public async Task<TenantInfo<Guid>?> GetByIdentifierAsync(
        string identifier, CancellationToken cancellationToken = default)
    {
        if (!Guid.TryParse(identifier, out var id) || id == Guid.Empty)
            return null;
        return await GetAsync(id, cancellationToken);
    }

    public async Task<TenantInfo<Guid>?> GetAsync(
        Guid id, CancellationToken cancellationToken = default)
    {
        if (id == Guid.Empty)
            return null;

        // The Clinic entity is the shared tenant directory root and is
        // explicitly NOT marked as a tenant-owned entity in DentalDb.
        await using var db = new DentalDb(options);
        var clinic = await db.Clinics.AsNoTracking()
            .Where(x => x.Id == id)
            .Select(x => new { x.Id })
            .SingleOrDefaultAsync(cancellationToken);

        return clinic is null
            ? null
            : new TenantInfo<Guid> { Id = clinic.Id, Identifier = clinic.Id.ToString("D") };
    }

    public async Task<IEnumerable<TenantInfo<Guid>>> GetAllAsync(
        CancellationToken cancellationToken = default)
    {
        await using var db = new DentalDb(options);
        var ids = await db.Clinics.AsNoTracking()
            .OrderBy(x => x.CreatedAt)
            .Select(x => x.Id)
            .ToListAsync(cancellationToken);

        return ids.Select(id =>
            new TenantInfo<Guid> { Id = id, Identifier = id.ToString("D") }).ToArray();
    }

    public async Task<IEnumerable<TenantInfo<Guid>>> GetAllAsync(
        int take, int skip, CancellationToken cancellationToken = default)
    {
        if (take < 0 || skip < 0)
            throw new ArgumentOutOfRangeException(take < 0 ? nameof(take) : nameof(skip));

        await using var db = new DentalDb(options);
        var ids = await db.Clinics.AsNoTracking()
            .OrderBy(x => x.CreatedAt)
            .Skip(skip)
            .Take(take)
            .Select(x => x.Id)
            .ToListAsync(cancellationToken);

        return ids.Select(id =>
            new TenantInfo<Guid> { Id = id, Identifier = id.ToString("D") }).ToArray();
    }

    // Tenant lifecycle is owned by the Clinic domain/service, not this
    // request-time resolver. Do not allow authentication middleware to mutate it.
    public Task<bool> AddAsync(TenantInfo<Guid> tenantInfo,
        CancellationToken cancellationToken = default) => Task.FromResult(false);

    public Task<bool> UpdateAsync(TenantInfo<Guid> tenantInfo,
        CancellationToken cancellationToken = default) => Task.FromResult(false);

    public Task<bool> RemoveAsync(Guid id,
        CancellationToken cancellationToken = default) => Task.FromResult(false);

    public Task<bool> RemoveByIdentifierAsync(string identifier,
        CancellationToken cancellationToken = default) => Task.FromResult(false);
}
