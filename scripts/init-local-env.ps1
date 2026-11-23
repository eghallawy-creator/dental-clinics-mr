#requires -Version 5.1
[CmdletBinding()]
param([switch]$Force)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot
$templatePath = Join-Path $root '.env.example'
$envPath = Join-Path $root '.env'

if (Test-Path -LiteralPath $envPath -PathType Leaf) {
  if (-not $Force) {
    throw '.env already exists. It was not overwritten. Use -Force only if you intend to rotate every local demo secret.'
  }
}

if (-not (Test-Path -LiteralPath $templatePath -PathType Leaf)) {
  throw "Missing environment template: $templatePath"
}

function New-HexSecret {
  param([ValidateRange(16, 128)][int]$Bytes = 32)
  $buffer = New-Object byte[] $Bytes
  $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
  try { $rng.GetBytes($buffer) } finally { $rng.Dispose() }
  return [BitConverter]::ToString($buffer).Replace('-', '').ToLowerInvariant()
}

function New-Base64UrlSecret {
  param([ValidateRange(16, 128)][int]$Bytes = 32)
  $buffer = New-Object byte[] $Bytes
  $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
  try { $rng.GetBytes($buffer) } finally { $rng.Dispose() }
  $encoded = [Convert]::ToBase64String($buffer).TrimEnd('=').Replace('+', '-').Replace('/', '_')
  return $encoded
}

$content = Get-Content -LiteralPath $templatePath -Raw
$replacements = @{
  'REPLACE_RANDOM_ROOT_PASSWORD' = (New-HexSecret -Bytes 32)
  'REPLACE_RANDOM_MIGRATOR_PASSWORD' = (New-HexSecret -Bytes 32)
  'REPLACE_RANDOM_APP_PASSWORD' = (New-HexSecret -Bytes 32)
  'REPLACE_WITH_64_HEX_CHAR_RANDOM_KEY' = (New-HexSecret -Bytes 32)
  'REPLACE_WITH_A_UNIQUE_RANDOM_SECRET_AT_LEAST_32_BYTES' = (New-HexSecret -Bytes 48)
  'REPLACE_WITH_12_PLUS_CHARACTER_PASSWORD' = (New-HexSecret -Bytes 24)
  'REPLACE_WITH_UNIQUE_16_PLUS_CHARACTER_PASSWORD' = (New-HexSecret -Bytes 32)
  'REPLACE_WITH_BASE64URL_32_BYTE_KEY' = (New-Base64UrlSecret -Bytes 32)
  'REPLACE_WITH_POWERSYNC_REPLICATION_PASSWORD' = (New-HexSecret -Bytes 32)
  'REPLACE_WITH_POWERSYNC_STORAGE_PASSWORD' = (New-HexSecret -Bytes 32)
}
foreach ($placeholder in $replacements.Keys) {
  if (-not $content.Contains($placeholder)) {
    throw "Environment template changed; expected placeholder was not found: $placeholder"
  }
  $content = $content.Replace($placeholder, $replacements[$placeholder])
}

if (-not $content.Contains('DENTAL_API_PORT=')) {
  $content += [Environment]::NewLine + 'DENTAL_API_PORT=5000' + [Environment]::NewLine
}

Set-Content -LiteralPath $envPath -Value $content -Encoding ASCII -NoNewline

# Restrict the generated secrets file to the current Windows identity.
$identity = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
$grant = $identity + ':(F)'
& icacls.exe $envPath /inheritance:r /grant:r $grant | Out-Null
if ($LASTEXITCODE -ne 0) {
  Write-Warning 'Could not restrict .env ACL automatically. Review its Windows file permissions before continuing.'
}

Write-Host 'Created .env with fresh random demo credentials.'
Write-Host 'Secrets were not printed and were not added to Git.'
Write-Host 'Use only synthetic demo records in this local Development stack.'
