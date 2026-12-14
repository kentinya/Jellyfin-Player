param(
  [Parameter(Mandatory = $true)][string]$Executable,
  [switch]$IdentityOnly
)
$ErrorActionPreference = 'Stop'
if (-not $IsWindows -or $env:GITHUB_ACTIONS -ne 'true') {
  throw 'Use a disposable Windows GitHub Actions runner.'
}
$exe = Get-Item -LiteralPath $Executable
if ($IdentityOnly) {
  $exe.VersionInfo | Select-Object CompanyName, ProductName | ConvertTo-Json -Compress
  exit
}

$player = Start-Process -FilePath $exe.FullName -WorkingDirectory $exe.DirectoryName -PassThru
try {
  $watch = [Diagnostics.Stopwatch]::StartNew()
  $firstSeen = $null
  do {
    $player.Refresh()
    if ($player.HasExited) { throw "Player exited before startup finished: $($player.ExitCode)" }
    if ($player.MainWindowHandle -ne [IntPtr]::Zero -and $player.MainWindowTitle -eq 'Jellyfin Cinema') {
      if ($null -eq $firstSeen) { $firstSeen = $watch.ElapsedMilliseconds }
      if (($watch.ElapsedMilliseconds - $firstSeen) -ge 2000) {
        Write-Host 'The installed player opened its Jellyfin Cinema window.'
        exit 0
      }
    } else {
      $firstSeen = $null
    }
    Start-Sleep -Milliseconds 250
  } while ($watch.Elapsed.TotalSeconds -lt 25)
  throw 'No stable Jellyfin Cinema window appeared within 25 seconds.'
} finally {
  # Only stop the process launched by this smoke test, before uninstalling.
  if (-not $player.HasExited) {
    $player.Kill()
    $player.WaitForExit(5000) | Out-Null
  }
  $player.Dispose()
}
