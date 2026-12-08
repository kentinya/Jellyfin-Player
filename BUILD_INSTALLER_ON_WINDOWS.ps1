$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
Write-Host 'Jellyfin Cinema RC1 | Windows installer build'
if (-not $IsWindows -and $PSVersionTable.PSVersion.Major -ge 6) { throw 'This script requires Windows.' }
& (Join-Path $PSScriptRoot 'tool/check_windows.ps1')
if ($LASTEXITCODE -ne 0) { throw 'Validation/build failed.' }
& (Join-Path $PSScriptRoot 'tool/package_windows.ps1') -RequireInstaller
if ($LASTEXITCODE -ne 0) { throw 'Installer packaging failed.' }
& (Join-Path $PSScriptRoot 'tool/verify_release.ps1')
if ($LASTEXITCODE -ne 0) { throw 'Artifact verification failed.' }
Write-Host 'Build finished. Look for the installer EXE under dist/'
