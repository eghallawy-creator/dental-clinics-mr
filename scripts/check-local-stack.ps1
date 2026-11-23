#requires -Version 5.1
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
try {
  $response = Invoke-RestMethod -Uri 'http://127.0.0.1:5000/health/ready' -TimeoutSec 4
  Write-Host ("API: " + $response.status)
} catch {
  Write-Error 'API is not ready. Run START-LOCAL-CLINIC.cmd and inspect Docker Compose logs.'
  exit 1
}
& docker compose --env-file .env -f infra/compose.yaml ps
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
