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
if (-not (Test-Path -LiteralPath 'pubspec.lock' -PathType Leaf)) { throw 'The checked-in pubspec.lock is required.' }
$lockPath = (Resolve-Path -LiteralPath 'pubspec.lock').Path
$lockBytes = [System.IO.File]::ReadAllBytes($lockPath)
$expectedLock = (Get-FileHash -LiteralPath $lockPath -Algorithm SHA256).Hash
Invoke-Checked 'Flutter doctor' @('doctor','-v')
try {
  Invoke-Checked 'Generate Windows platform' @('create','--no-pub','--platforms=windows','.')
} finally {
  # Flutter 3.47 writes an SDK-only template lock even with --no-pub.
  # Restore the candidate's exact bytes before resolving any dependencies.
  [System.IO.File]::WriteAllBytes($lockPath, $lockBytes)
}
Invoke-Checked 'Resolve dependencies' @('pub','get','--enforce-lockfile')
Invoke-Checked 'Static analysis' @('analyze','--no-pub','lib','test','packages','tool/live_jellyfin')
if (-not $SkipTests) { Invoke-Checked 'Unit tests' @('test','--no-pub') }
$versionLine = Get-Content pubspec.yaml | Where-Object { $_ -match '^version:\s*' } | Select-Object -First 1
if ($versionLine -notmatch '^version:\s*([^+\s]+)\+(\d+)\s*$') { throw 'Invalid pubspec version' }
$version = $Matches[1]
$buildNumber = $Matches[2]
Invoke-Checked 'Build Windows Release' @('build','windows','--release','--no-pub', "--build-name=$version", "--build-number=$buildNumber", "--dart-define=APP_VERSION=$version")
if ((Get-FileHash -LiteralPath $lockPath -Algorithm SHA256).Hash -ne $expectedLock) { throw 'The Windows build changed pubspec.lock.' }
# Exercise real Win32 fullscreen behavior on the same code compiled into the plugin.
$cmake = Get-Command cmake -ErrorAction SilentlyContinue
if ($cmake) {
  $cmakePath = $cmake.Source
} else {
  $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
  if (-not (Test-Path $vswhere)) { throw 'CMake and vswhere are missing' }
  $cmakePath = & $vswhere -latest -products '*' -find 'Common7/IDE/CommonExtensions/Microsoft/CMake/CMake/bin/cmake.exe' | Select-Object -First 1
  if (-not $cmakePath) { throw 'Visual Studio CMake not found' }
}
& $cmakePath --build build/windows/x64 --config Release --target cinema_window_smoke
if ($LASTEXITCODE -ne 0) { throw 'Native fullscreen smoke build failed' }
$smoke = Join-Path (Get-Location) 'build/windows/x64/cinema_window_smoke/Release/cinema_window_smoke.exe'
if (-not (Test-Path $smoke)) { throw "Native fullscreen smoke executable missing: $smoke" }
& $smoke
if ($LASTEXITCODE -ne 0) { throw "Native fullscreen smoke test failed (exit $LASTEXITCODE)" }
Write-Host 'Native fullscreen and tray smoke tests passed (tray shell registration simulated)'
$release = Join-Path (Get-Location) 'build/windows/x64/runner/Release'
if (-not (Test-Path $release)) { throw "Release folder not found: $release" }
$exe = Join-Path $release 'jellyfin_universal_player.exe'
if (-not (Test-Path $exe)) { throw "Executable missing: $exe" }
Write-Host "Release validated at: $release"
Write-Host 'Distribute all files in the Release directory (including DLLs and data).'
