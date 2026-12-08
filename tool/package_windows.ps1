param([switch]$Build, [switch]$RequireInstaller)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location (Resolve-Path (Join-Path $PSScriptRoot '..'))
if ($Build) { & (Join-Path $PSScriptRoot 'check_windows.ps1'); if ($LASTEXITCODE -ne 0) { throw 'Build failed' } }
$release = Join-Path (Get-Location) 'build/windows/x64/runner/Release'
$exe = Join-Path $release 'jellyfin_universal_player.exe'
if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { throw "Release executable missing: $exe" }
$data = Join-Path $release 'data'
if (-not (Test-Path -LiteralPath $data -PathType Container)) { throw 'Flutter data directory missing from Release bundle' }
$dlls = @(Get-ChildItem -LiteralPath $release -Filter '*.dll' -File)
if ($dlls.Count -eq 0) { throw 'No runtime DLLs found: incomplete release directory' }
$out = Join-Path (Get-Location) 'dist'
New-Item -ItemType Directory -Force -Path $out | Out-Null
$versionLine = Get-Content pubspec.yaml | Where-Object { $_ -match '^version:\s*' } | Select-Object -First 1
if ($versionLine -notmatch '^version:\s*([^+\s]+)\+(\d+)\s*
$archive = Join-Path $out "Jellyfin-Cinema-$version-Windows-x64-portable.zip"
if (Test-Path $archive) { Remove-Item $archive -Force }
Compress-Archive -Path (Join-Path $release '*') -DestinationPath $archive -CompressionLevel Optimal
if (-not (Test-Path $archive)) { throw 'Portable archive was not created' }
# A SHA-256 checksum is always generated from the actual binary package.
$hash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
$checksum = Join-Path $out 'SHA256SUMS.txt'
Set-Content -Path $checksum -Value "$hash  $(Split-Path $archive -Leaf)" -Encoding ascii
Write-Host "Portable bundle: $archive"
Write-Host "SHA256: $hash"
$iscc = Get-Command ISCC.exe -ErrorAction SilentlyContinue
if (-not $iscc) {
  $candidates = @()
  if (${env:ProgramFiles(x86)}) { $candidates += Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6/ISCC.exe' }
  if ($env:ProgramFiles) { $candidates += Join-Path $env:ProgramFiles 'Inno Setup 6/ISCC.exe' }
  foreach ($candidate in $candidates) {
    if (Test-Path -LiteralPath $candidate -PathType Leaf) { $iscc = @{ Source = $candidate }; break }
  }
}
if ($iscc) {
  & $iscc.Source "/DMyAppVersion=$version" (Join-Path (Get-Location) 'installer/JellyfinCinema.iss')
  if ($LASTEXITCODE -ne 0) { throw 'Inno Setup compilation failed' }
  $installer = Join-Path $out "Jellyfin-Cinema-$version-Windows-x64-Setup.exe"
  if (-not (Test-Path $installer)) { throw "Installer missing: $installer" }
  $installerHash = (Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash.ToLowerInvariant()
  Add-Content -Path $checksum -Value "$installerHash  $(Split-Path $installer -Leaf)" -Encoding ascii
  Write-Host "Installer: $installer"
} elseif ($RequireInstaller) {
  throw 'Inno Setup not found; installer is required by -RequireInstaller'
} else {
  Write-Warning 'Inno Setup not found: portable package only; no installer produced.'
}
) { throw 'Invalid pubspec version' }
$version = $Matches[1]
$archive = Join-Path $out "Jellyfin-Cinema-$version-Windows-x64-portable.zip"
if (Test-Path $archive) { Remove-Item $archive -Force }
Compress-Archive -Path (Join-Path $release '*') -DestinationPath $archive -CompressionLevel Optimal
if (-not (Test-Path $archive)) { throw 'Portable archive was not created' }
# A SHA-256 checksum is always generated from the actual binary package.
$hash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
$checksum = Join-Path $out 'SHA256SUMS.txt'
Set-Content -Path $checksum -Value "$hash  $(Split-Path $archive -Leaf)" -Encoding ascii
Write-Host "Portable bundle: $archive"
Write-Host "SHA256: $hash"
$iscc = Get-Command ISCC.exe -ErrorAction SilentlyContinue
if (-not $iscc) {
  $candidates = @()
  if (${env:ProgramFiles(x86)}) { $candidates += Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6/ISCC.exe' }
  if ($env:ProgramFiles) { $candidates += Join-Path $env:ProgramFiles 'Inno Setup 6/ISCC.exe' }
  foreach ($candidate in $candidates) {
    if (Test-Path -LiteralPath $candidate -PathType Leaf) { $iscc = @{ Source = $candidate }; break }
  }
}
if ($iscc) {
  & $iscc.Source (Join-Path (Get-Location) 'installer/JellyfinCinema.iss')
  if ($LASTEXITCODE -ne 0) { throw 'Inno Setup compilation failed' }
  $installer = Join-Path $out "Jellyfin-Cinema-$version-Windows-x64-Setup.exe"
  if (-not (Test-Path $installer)) { throw "Installer missing: $installer" }
  $installerHash = (Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash.ToLowerInvariant()
  Add-Content -Path $checksum -Value "$installerHash  $(Split-Path $installer -Leaf)" -Encoding ascii
  Write-Host "Installer: $installer"
} elseif ($RequireInstaller) {
  throw 'Inno Setup not found; installer is required by -RequireInstaller'
} else {
  Write-Warning 'Inno Setup not found: portable package only; no installer produced.'
}
