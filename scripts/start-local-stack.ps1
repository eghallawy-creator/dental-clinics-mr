#requires -Version 5.1
[CmdletBinding()]
param([switch]$Rebuild, [switch]$WithPowerSync)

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
  $composePrefix = @('compose', '--env-file', '.env', '-f', 'infra/compose.yaml')
  if ($WithPowerSync) {
    if (-not (Get-Command python -ErrorAction SilentlyContinue)) {
      throw 'Python 3 is required only for the optional PowerSync profile config generation.'
    }
    $configBase64 = & python (Join-Path $PSScriptRoot 'build_powersync_config.py')
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace(($configBase64 -join ''))) {
      throw 'Could not build the PowerSync clinical service configuration.'
    }
    $env:POWERSYNC_CONFIG_B64 = ($configBase64 -join '').Trim()
    $composePrefix += @('-f', 'infra/compose.powersync.yaml', '--profile', 'clinical-powersync')
  }
  $arguments = $composePrefix + @('up', '-d')
  if ($Rebuild) { $arguments += '--build' }
  Write-Host 'Starting PostgreSQL, migrations, local signing keys, and one synthetic clinic.'
  if ($WithPowerSync) {
    Write-Host 'The opt-in PowerSync profile grants a local replication role access to the synthetic database only.'
  }
  & docker @arguments
  if ($LASTEXITCODE -ne 0) { throw 'Docker Compose failed. Review migration/bootstrap/PowerSync logs before retrying.' }

  $ready = $false
  for ($i = 0; $i -lt 60; $i++) {
    try {
      $response = Invoke-RestMethod -Uri 'http://127.0.0.1:5000/health/ready' -TimeoutSec 3
      if ($response.status -eq 'ready') { $ready = $true; break }
    } catch { Start-Sleep -Seconds 2 }
  }
  if (-not $ready) {
    Write-Host 'The API did not become ready. Recent service logs follow:'
    $logServices = @('postgres', 'migrate-initial', 'provision-rls-secret', 'migrate-security', 'bootstrap-demo', 'api')
    if ($WithPowerSync) { $logServices += @('provision-powersync', 'powersync') }
    $logArguments = $composePrefix + @('logs', '--tail', '100') + $logServices
    & docker @logArguments
    throw 'Local API readiness check failed. Do not enter patient data.'
  }

  Write-Host 'Local API is ready at http://127.0.0.1:5000/health/ready.'
  Write-Host 'Database port 5432 and API port 5000 are bound to loopback only.'
  if ($WithPowerSync) {
    $psArguments = $composePrefix + @('ps', '--status', 'running', '--services')
    $services = & docker @psArguments
    if ($LASTEXITCODE -ne 0 -or $services -notcontains 'powersync') {
      $powerSyncLogArguments = $composePrefix + @('logs', '--tail', '120', 'provision-powersync', 'powersync')
      & docker @powerSyncLogArguments
      throw 'The PowerSync service did not stay running. Do not enable offline clinical workflows.'
    }
    Write-Host 'Local PowerSync service is listening on http://127.0.0.1:8088.'
  }
  Write-Host 'Demo bootstrap is Development-only. Use only synthetic test records.'
} finally {
  Pop-Location
}
