param([string]$Dist = 'dist')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location (Resolve-Path (Join-Path $PSScriptRoot '..'))
if (-not (Test-Path $Dist -PathType Container)) { throw "Distribution directory not found: $Dist" }
$checksums = Join-Path $Dist 'SHA256SUMS.txt'
if (-not (Test-Path $checksums -PathType Leaf)) { throw 'SHA256SUMS.txt missing' }
$lines = @(Get-Content $checksums | Where-Object { $_.Trim() -ne '' })
if ($lines.Count -eq 0) { throw 'Checksum file is empty' }
foreach ($line in $lines) {
  if ($line -notmatch '^([0-9a-fA-F]{64})  (.+)$') { throw "Malformed checksum entry: $line" }
  $expected = $Matches[1].ToLowerInvariant()
  $filename = $Matches[2]
  if ([IO.Path]::GetFileName($filename) -ne $filename) { throw "Unsafe filename in checksum list: $filename" }
  $path = Join-Path $Dist $filename
  if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing artifact: $filename" }
  $actual = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
  if ($actual -ne $expected) { throw "Checksum mismatch: $filename" }
  Write-Host "VERIFIED $filename"
}
Write-Host 'All listed release artifacts verified.'
