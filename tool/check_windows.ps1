param([switch]$SkipTests)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location (Resolve-Path (Join-Path $PSScriptRoot '..'))
if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) { throw 'Windows is required for this build.' }
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) { throw 'Flutter SDK missing from PATH.' }
function Invoke-Checked([string]$Step, [string[]]$Arguments) {
  Write-Host "==> $Step"
  & flutter @Arguments
  if ($LASTEXITCODE -ne 0) { throw "$Step failed (exit $LASTEXITCODE)" }
}
Invoke-Checked 'Flutter doctor' @('doctor','-v')
Invoke-Checked 'Generate Windows platform' @('create','--platforms=windows','.')
Invoke-Checked 'Resolve dependencies' @('pub','get')
Invoke-Checked 'Static analysis' @('analyze')
if (-not $SkipTests) { Invoke-Checked 'Unit tests' @('test') }
$versionLine = Get-Content pubspec.yaml | Where-Object { $_ -match '^version:\s*' } | Select-Object -First 1
if ($versionLine -notmatch '^version:\s*([^+\s]+)\+(\d+)\s*
$release = Join-Path (Get-Location) 'build/windows/x64/runner/Release'
if (-not (Test-Path $release)) { throw "Release folder not found: $release" }
$exe = Join-Path $release 'jellyfin_universal_player.exe'
if (-not (Test-Path $exe)) { throw "Executable missing: $exe" }
Write-Host "Release validated at: $release"
Write-Host 'Distribute all files in the Release directory (including DLLs and data).'
) { throw 'Invalid pubspec version' }
$version = $Matches[1]
$buildNumber = $Matches[2]
Invoke-Checked 'Build Windows Release' @('build','windows','--release', "--build-name=$version", "--build-number=$buildNumber", "--dart-define=APP_VERSION=$version")
$release = Join-Path (Get-Location) 'build/windows/x64/runner/Release'
if (-not (Test-Path $release)) { throw "Release folder not found: $release" }
$exe = Join-Path $release 'jellyfin_universal_player.exe'
if (-not (Test-Path $exe)) { throw "Executable missing: $exe" }
Write-Host "Release validated at: $release"
Write-Host 'Distribute all files in the Release directory (including DLLs and data).'
