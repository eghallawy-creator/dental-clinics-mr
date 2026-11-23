#requires -Version 5.1
<#
.SYNOPSIS
  Runs the real Dental Clinics MR Flutter Windows client locally, with synthetic data only.
.DESCRIPTION
  From the repository root, use:
    powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\windows-local-demo.ps1 -Mode run
    powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\windows-local-demo.ps1 -Mode test
    powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\windows-local-demo.ps1 -Mode package
  No GitHub-hosted runner, Vercel, Apple account, production server, or patient data is used.
  Requires Flutter SDK and Visual Studio with the "Desktop development with C++" workload.
#>
[CmdletBinding()]
param(
  [ValidateSet('doctor', 'run', 'test', 'package')]
  [string]$Mode = 'run',
  [string]$ApiBaseUrl = 'http://127.0.0.1:5000',
  [string]$PowerSyncEndpoint = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Invoke-Checked {
  param(
    [Parameter(Mandatory)][string]$Program,
    [Parameter(Mandatory)][string[]]$Arguments
  )
  Write-Host ('> ' + $Program + ' ' + ($Arguments -join ' '))
  & $Program @Arguments
  if ($LASTEXITCODE -ne 0) {
    throw "$Program failed with exit code $LASTEXITCODE"
  }
}

if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
  throw 'This script builds Windows desktop apps and must be run on Windows.'
}

if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
  throw 'Flutter is not installed or not on PATH. Follow https://docs.flutter.dev/platform-integration/windows/setup'
}

[Uri]$uri = $null
if (-not [Uri]::TryCreate($ApiBaseUrl, [UriKind]::Absolute, [ref]$uri)) {
  throw 'API_BASE_URL must be an absolute URL.'
}
$isLoopback = $uri.Host -in @('localhost', '127.0.0.1', '::1')
if (($uri.Scheme -ne 'https') -and -not ($uri.Scheme -eq 'http' -and $isLoopback)) {
  throw 'Only HTTPS API endpoints are accepted, except HTTP on local loopback for synthetic development.'
}

$root = Split-Path -Parent $PSScriptRoot
$app = Join-Path $root 'apps\clinic_app'
$envPath = Join-Path $root '.env'
if ([string]::IsNullOrWhiteSpace($PowerSyncEndpoint) -and (Test-Path -LiteralPath $envPath -PathType Leaf)) {
  $endpointLine = Get-Content -LiteralPath $envPath | Where-Object { $_ -match '^DENTAL_POWERSYNC_ENDPOINT=' } | Select-Object -First 1
  if ($endpointLine) { $PowerSyncEndpoint = $endpointLine.Substring('DENTAL_POWERSYNC_ENDPOINT='.Length).Trim() }
}
$offlineLeaseJwk = ''
try {
  $jwkResponse = Invoke-RestMethod -Uri ($ApiBaseUrl.TrimEnd('/') + '/api/v1/devices/offline-lease/jwk') -TimeoutSec 5
  $offlineLeaseJwk = ConvertTo-Json -InputObject $jwkResponse -Compress -Depth 8
} catch {
  Write-Warning 'Offline lease public JWK was not fetched. The app can run online, but cannot verify a new offline lease until it is provisioned.'
}
$dartDefines = @("--dart-define=API_BASE_URL=$ApiBaseUrl")
if (-not [string]::IsNullOrWhiteSpace($offlineLeaseJwk)) {
  $dartDefines += "--dart-define=OFFLINE_LEASE_PUBLIC_JWK=$offlineLeaseJwk"
}
if (-not [string]::IsNullOrWhiteSpace($PowerSyncEndpoint)) {
  $dartDefines += "--dart-define=POWER_SYNC_ENDPOINT=$PowerSyncEndpoint"
}
if (-not (Test-Path (Join-Path $app 'pubspec.yaml') -PathType Leaf)) {
  throw 'Run the script from a full dental-clinics-mr Git checkout. Missing apps\clinic_app\pubspec.yaml.'
}

Push-Location $app
try {
  Write-Host 'Dental Clinics MR | local Windows / synthetic demo only'
  Write-Host 'No actual patient records, production secrets or public backend.'
  Invoke-Checked -Program 'flutter' -Arguments @('--version')
  & flutter doctor -v
  if ($Mode -eq 'doctor') { return }

  Invoke-Checked -Program 'flutter' -Arguments @('config', '--enable-windows-desktop')
  Invoke-Checked -Program 'flutter' -Arguments @(
    'create', '--platforms=windows', '--org=com.dentalclinics',
    '--project-name=mr', '--no-pub', '.'
  )

  # The metadata tool uses repository-relative paths, not paths relative to apps/clinic_app.
  # Switch temporarily to the repo root so the generated Windows files are actually found.
  $python = Get-Command 'python' -ErrorAction SilentlyContinue
  $pyLauncher = Get-Command 'py' -ErrorAction SilentlyContinue
  if ($pyLauncher -or $python) {
    Push-Location $root
    try {
      if ($pyLauncher) {
        Invoke-Checked -Program 'py' -Arguments @('-3', 'scripts/configure_windows_metadata.py')
      } else {
        Invoke-Checked -Program 'python' -Arguments @('scripts/configure_windows_metadata.py')
      }
    } finally {
      Pop-Location
    }
  } else {
    Write-Warning 'Python 3 not found; keeping generated default Windows EXE/window metadata.'
  }

  Invoke-Checked -Program 'flutter' -Arguments @('pub', 'get')

  if ($Mode -in @('test', 'package')) {
    Invoke-Checked -Program 'flutter' -Arguments @('analyze', '--fatal-infos')
    Invoke-Checked -Program 'flutter' -Arguments @('test', '--reporter', 'expanded')
    Invoke-Checked -Program 'flutter' -Arguments @(
      'test', 'integration_test/device_smoke_test.dart', '-d', 'windows',
      '--reporter', 'expanded'
    )
  }

  if ($Mode -eq 'run') {
    Write-Host 'The app login screen has an offline FAKE-data button; no API is needed to test it.'
    $runArguments = @('run', '-d', 'windows') + $dartDefines
    Invoke-Checked -Program 'flutter' -Arguments $runArguments
    return
  }

  if ($Mode -eq 'test') {
    Write-Host 'Windows Flutter unit/widget/integration tests passed.'
    return
  }

  $buildArguments = @('build', 'windows', '--release') + $dartDefines
  Invoke-Checked -Program 'flutter' -Arguments $buildArguments
  $releaseDir = Join-Path $app 'build\windows\x64\runner\Release'
  if (-not (Test-Path $releaseDir -PathType Container)) {
    throw "Windows release folder not found: $releaseDir"
  }
  $exes = @(Get-ChildItem -LiteralPath $releaseDir -Filter '*.exe' -File)
  if ($exes.Count -ne 1) {
    throw "Expected one Windows executable in release folder; found $($exes.Count)."
  }
  # A portable Flutter Windows build must contain the EXE, engine DLL and data folder.
  $flutterEngine = Join-Path $releaseDir 'flutter_windows.dll'
  $dataDir = Join-Path $releaseDir 'data'
  $assetsDir = Join-Path $dataDir 'flutter_assets'
  foreach ($required in @($flutterEngine, $dataDir, $assetsDir)) {
    if (-not (Test-Path -LiteralPath $required)) {
      throw "Incomplete Windows release; required file or folder missing: $required"
    }
  }
  $output = Join-Path $app 'build\windows-qa'
  New-Item -ItemType Directory -Path $output -Force | Out-Null

  # Preserve existing QA artifacts; never silently overwrite a prior working ZIP.
  $stamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
  $zip = Join-Path $output "DentalClinicsMR-Windows-x64-UNSIGNED-FAKE-ONLY-$stamp.zip"
  if (Test-Path -LiteralPath $zip) {
    throw "QA ZIP name already exists; refusing to overwrite: $zip"
  }
  Compress-Archive -Path (Join-Path $releaseDir '*') -DestinationPath $zip
  if ((Get-Item -LiteralPath $zip).Length -eq 0) {
    throw 'ZIP archive was created empty.'
  }

  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $archive = [System.IO.Compression.ZipFile]::OpenRead($zip)
  try {
    $entries = @($archive.Entries | ForEach-Object { $_.FullName.Replace('\', '/') })
    foreach ($requiredEntry in @($exes[0].Name, 'flutter_windows.dll', 'data/icudtl.dat')) {
      if ($entries -notcontains $requiredEntry) {
        throw "Incomplete Windows ZIP; missing entry: $requiredEntry"
      }
    }
    if (@($entries | Where-Object { $_ -like 'data/flutter_assets/*' }).Count -eq 0) {
      throw 'Incomplete Windows ZIP; Flutter assets were not packaged.'
    }
  } finally {
    $archive.Dispose()
  }
  $hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $zip).Hash.ToLowerInvariant()
  $hashPath = "$zip.sha256.txt"
  Set-Content -LiteralPath $hashPath -Value "$hash  $(Split-Path -Leaf $zip)" -Encoding Ascii
  $isccCommand = Get-Command 'ISCC.exe' -ErrorAction SilentlyContinue
  $programFilesX86 = [Environment]::GetFolderPath('ProgramFilesX86')
  $isccPath = if ($isccCommand) { $isccCommand.Source } else {
    Join-Path $programFilesX86 'Inno Setup 6\ISCC.exe'
  }
  if (-not (Test-Path -LiteralPath $isccPath -PathType Leaf)) {
    throw 'Inno Setup 6 is required to create the installable Setup EXE. Install it from https://jrsoftware.org/isinfo.php and retry.'
  }
  $installerDir = Join-Path $app 'build\windows\installer'
  New-Item -ItemType Directory -Path $installerDir -Force | Out-Null
  $installerScript = Join-Path $root 'scripts\windows-installer.iss'
  Invoke-Checked -Program $isccPath -Arguments @('/Qp', $installerScript)
  $installer = Join-Path $installerDir 'DentalClinicsMR-Setup-x64-UNSIGNED.exe'
  if (-not (Test-Path -LiteralPath $installer -PathType Leaf) -or
      (Get-Item -LiteralPath $installer).Length -lt 1MB) {
    throw 'Inno Setup did not produce a valid installer executable.'
  }
  $installerHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $installer).Hash.ToLowerInvariant()
  Set-Content -LiteralPath "$installer.sha256.txt" -Value "$installerHash  $(Split-Path -Leaf $installer)" -Encoding Ascii

  Write-Host "Windows app executable: $($exes[0].Name)"
  Write-Host "Unsigned synthetic QA ZIP: $zip"
  Write-Host "ZIP SHA-256: $hash"
  Write-Host "Unsigned installable Setup EXE: $installer"
  Write-Host "Installer SHA-256: $installerHash"
  Write-Warning 'Unsigned engineering installer; Windows SmartScreen may warn. Not approved for clinical use.'
} finally {
  Pop-Location
}
