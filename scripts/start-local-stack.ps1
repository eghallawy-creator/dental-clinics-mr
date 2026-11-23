#requires -Version 5.1
[CmdletBinding()]
param([switch]$Rebuild)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$envPath = Join-Path $root '.env'

if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
  throw 'Docker CLI is missing. Install Docker Desktop and enable the WSL 2 backend.'
}
$dockerVersion = & docker compose version 2>&1
if ($LASTEXITCODE -ne 0) {
  throw 'Docker Compose v2 is required. Update Docker Desktop.'
}
if (-not (Test-Path -LiteralPath $envPath -PathType Leaf)) {
  & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'init-local-env.ps1')
  if ($LASTEXITCODE -ne 0) { throw 'Could not create the local .env file.' }
}

Push-Location $root
try {
  $arguments = @('compose', '--env-file', '.env', '-f', 'infra/compose.yaml', 'up', '-d')
  if ($Rebuild) { $arguments += '--build' }
  Write-Host 'Starting PostgreSQL, applying migrations, provisioning the local RLS key, and bootstrapping one synthetic clinic.'
  & docker @arguments
  if ($LASTEXITCODE -ne 0) { throw 'Docker Compose failed. Review migration/bootstrap logs before retrying.' }

  $ready = $false
  for ($i = 0; $i -lt 60; $i++) {
    try {
      $response = Invoke-RestMethod -Uri 'http://127.0.0.1:5000/health/ready' -TimeoutSec 3
      if ($response.status -eq 'ready') { $ready = $true; break }
    } catch { Start-Sleep -Seconds 2 }
  }
  if (-not $ready) {
    Write-Host 'The API did not become ready. Recent service logs follow:'
    & docker compose --env-file .env -f infra/compose.yaml logs --tail 100 postgres migrate-initial provision-rls-secret migrate-security bootstrap-demo api
    throw 'Local API readiness check failed. Do not enter patient data.'
  }

  Write-Host 'Local API is ready at http://127.0.0.1:5000/health/ready.'
  Write-Host 'Database port 5432 and API port 5000 are bound to loopback only.'
  Write-Host 'Demo bootstrap is Development-only. Use only synthetic test records.'
} finally {
  Pop-Location
}
