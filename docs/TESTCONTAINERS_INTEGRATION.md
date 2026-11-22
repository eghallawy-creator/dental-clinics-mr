# Testcontainers / PostgreSQL integration — synthetic-only

The supplied Testcontainers for .NET source archive was reviewed. This project
uses the published `Testcontainers.PostgreSql` NuGet package (4.17.0);
the upstream library source tree is **not vendored** into the application.

- Test project: `backend/Dental.Api.Tests`
- New test: `PostgreSqlTenantContainerTests`
- Docker image: `postgres:17`, run on a disposable Docker-managed instance
- Required tools: .NET 10 SDK and a running Docker daemon
- No real patients, diagnoses, images, passwords or production connections

Run ordinary unit tests without Docker:

```bash
dotnet test backend/Dental.Api.Tests/Dental.Api.Tests.csproj -c Release --filter 'Category!=Docker'
```

Run the real-PostgreSQL integration test with Docker available:

```bash
dotnet test backend/Dental.Api.Tests/Dental.Api.Tests.csproj -c Release --filter 'Category=Docker'
```

The GitHub `Backend CI` workflow runs the two groups independently.
The container test verifies EF Core / Finbuckle tenant query filters and
cross-tenant write rejection against the real PostgreSQL provider.

**Security boundary:** This test does not install production RLS policies
and therefore does *not* prove database-level isolation. Keep
`.github/workflows/api-smoke.yml` and `scripts/smoke_rls.py` as mandatory
checks for the deployed `FORCE ROW LEVEL SECURITY`, real role permissions,
and tamper-resistant tenant context. Recovery drills are a separate gate.

The external Testcontainers project is MIT-licensed:
https://github.com/testcontainers/testcontainers-dotnet/blob/develop/LICENSE.
The package dependency retains its upstream license metadata.
