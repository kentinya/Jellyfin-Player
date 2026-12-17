param([Parameter(Mandatory = $true)][string]$Version)
$ErrorActionPreference = 'Stop'
Set-Location (Resolve-Path (Join-Path $PSScriptRoot '..'))
if ($Version -cnotmatch '^[1-9][0-9]*\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$') { throw 'Invalid version' }
# Only this separately traceable Windows build has this corresponding-source bundle.
$dll = 'build/windows/x64/runner/Release/libmpv-2.dll'
$mpv = '899856586476c8ae8b6d5f781196458cca251f1427717742ee232a1299a948a5'
if (-not (Test-Path -LiteralPath $dll -PathType Leaf) -or
    (Get-FileHash -LiteralPath $dll -Algorithm SHA256).Hash -ine $mpv) {
  throw 'The packaged Windows libmpv does not match the traceable build. No source asset will be staged.'
}
$out = 'dist/windows-native-source'
New-Item -ItemType Directory -Force -Path $out | Out-Null
$target = Join-Path $out "Jellyfin-Cinema-$Version-Windows-x64-Libmpv-Corresponding-Source.tar.xz"
$uri = 'https://github.com/immuch360/libmpv-builds/releases/download/libmpv-windows-20261113-2/libmpv-windows-20261113-2-sources.tar.xz'
& curl.exe --fail --silent --show-error --location --retry 2 --max-time 240 $uri -o "$target.tmp"
if ($LASTEXITCODE -ne 0) { throw 'Could not download the corresponding source' }
if ((Get-FileHash -LiteralPath "$target.tmp" -Algorithm SHA256).Hash -ine
    '7183615e85410957e71a7c3927356019d329591121fdf24fb90f29b8cf4f9073') {
  throw 'Corresponding source hash mismatch'
}
Move-Item -LiteralPath "$target.tmp" -Destination $target -Force
