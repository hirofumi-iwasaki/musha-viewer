# Verify the Windows release build and produce the zip release asset.
# Run after `flutter build windows --release` on x64.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location (Join-Path $PSScriptRoot '..')

$release = 'build\windows\x64\runner\Release'
$exe = Join-Path $release 'musha_viewer.exe'
$dll = Join-Path $release 'musha_c2pa.dll'
# The Visual C++ runtime is installed app-local by windows/CMakeLists.txt.
$vcRuntime = @('msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll')
foreach ($path in @($exe, $dll, (Join-Path $release 'flutter_windows.dll'), (Join-Path $release 'data\app.so')) + ($vcRuntime | ForEach-Object { Join-Path $release $_ })) {
  if (-not (Test-Path $path)) { throw "Missing $path" }
}

function Get-PeMachine([string]$path) {
  $bytes = [System.IO.File]::ReadAllBytes((Resolve-Path $path))
  $pe = [BitConverter]::ToInt32($bytes, 0x3c)
  return [BitConverter]::ToUInt16($bytes, $pe + 4)
}
foreach ($binary in @($exe, $dll)) {
  $machine = Get-PeMachine $binary
  Write-Host ("{0}: machine 0x{1:X4}" -f $binary, $machine)
  if ($machine -ne 0x8664) { throw "$binary is not x64" }
}

# The DLL must export the verifier and preview decoder.
$dllText = [System.Text.Encoding]::ASCII.GetString([System.IO.File]::ReadAllBytes((Resolve-Path $dll)))
foreach ($symbol in @('musha_c2pa_verify', 'musha_c2pa_verify_online', 'musha_c2pa_free', 'musha_preview_decode', 'musha_preview_free')) {
  if (-not $dllText.Contains($symbol)) { throw "musha_c2pa.dll does not export $symbol" }
}

$staging = 'dist\windows\Musha Viewer'
if (Test-Path 'dist\windows') { Remove-Item -Recurse -Force 'dist\windows' }
New-Item -ItemType Directory -Force -Path (Join-Path $staging 'Licenses') | Out-Null
Copy-Item -Recurse -Path (Join-Path $release '*') -Destination $staging
Copy-Item LICENSE, THIRD_PARTY_NOTICES.md -Destination (Join-Path $staging 'Licenses')
python scripts/collect-native-licenses.py --output (Join-Path $staging 'Licenses\THIRD_PARTY_LICENSES')
if ($LASTEXITCODE -ne 0) { throw 'License collection failed' }

$archive = 'dist\musha-viewer-windows-x64.zip'
if (Test-Path $archive) { Remove-Item -Force $archive }
Compress-Archive -Path $staging -DestinationPath $archive

# Check the archive contents.
$inspection = Join-Path ([System.IO.Path]::GetTempPath()) ([System.Guid]::NewGuid())
Expand-Archive -Path $archive -DestinationPath $inspection
foreach ($path in @('Musha Viewer\musha_viewer.exe', 'Musha Viewer\musha_c2pa.dll', 'Musha Viewer\Licenses\THIRD_PARTY_LICENSES\INDEX.md') + ($vcRuntime | ForEach-Object { "Musha Viewer\$_" })) {
  if (-not (Test-Path (Join-Path $inspection $path))) { throw "Archive is missing $path" }
}
Get-ChildItem (Join-Path $inspection 'Musha Viewer') -Filter *.dll | ForEach-Object { Write-Host "bundled: $($_.Name)" }
Remove-Item -Recurse -Force $inspection
Get-FileHash -Algorithm SHA256 $archive | Format-List
