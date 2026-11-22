# Testcontainers / PostgreSQL integration — synthetic-only

The supplied Testcontainers for .NET source archive was reviewed, including its
PostgreSQL module and MIT license. Its source snapshot declares version 4.18.0;
the project pins the published NuGet release 4.17.0, which was the latest
published package verified during integration. The upstream library source tree
is **not vendored** into the application.

- Upstream source: https://github.com/testcontainers/testcontainers-dotnet
- Published package: https://www.nuget.org/packages/Testcontainers.PostgreSql/4.17.0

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
