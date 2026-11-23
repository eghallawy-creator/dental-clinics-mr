#requires -Version 5.1
[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
  & docker compose --env-file .env -f infra/compose.yaml -f infra/compose.powersync.yaml --profile clinical-powersync down
  if ($LASTEXITCODE -ne 0) { throw 'Docker Compose shutdown failed.' }
  Write-Host 'Local services stopped. The PostgreSQL volume was preserved; no data volume was deleted.'
} finally {
  Pop-Location
}
