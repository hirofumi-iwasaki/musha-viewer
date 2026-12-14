# Produce and inspect an unsigned, non-store MSIX trial from the CI ZIP staging.
# Run scripts/package-windows.ps1 first; this never signs or submits a package.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location (Join-Path $PSScriptRoot '..')

$source = (Resolve-Path 'dist\windows\Musha Viewer').Path
$versionLine = @(Get-Content 'pubspec.yaml' | Where-Object { $_ -match '^version:\s*\d+\.\d+\.\d+\+\d+\s*$' })
if ($versionLine.Count -ne 1 -or $versionLine[0] -notmatch '^version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)\s*$') {
  throw 'Expected one stable pubspec version with a numeric build number'
}
$parts = @($Matches[1], $Matches[2], $Matches[3], $Matches[4]) | ForEach-Object { [uint64]$_ }
if (@($parts | Where-Object { $_ -gt 65535 }).Count -ne 0) { throw 'MSIX version component exceeds 65535' }
$version = $parts -join '.'
$identity = 'MushaViewer.Trial'
$publisher = 'CN=Musha Viewer Trial'
$sdkBin = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
$makeAppx = Get-ChildItem $sdkBin -Directory | Where-Object { $_.Name -match '^\d+\.\d+\.\d+\.\d+$' } |
  Sort-Object { [version]$_.Name } -Descending |
  ForEach-Object { Join-Path $_.FullName 'x64\makeappx.exe' } |
  Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $makeAppx) { throw 'Windows SDK x64 MakeAppx.exe not found' }
$work = Join-Path ([IO.Path]::GetTempPath()) ("musha-msix-trial-" + [guid]::NewGuid())
$stage = Join-Path $work 'stage'
$unpacked = Join-Path $work 'unpacked'
$package = Join-Path (Resolve-Path 'dist').Path 'musha-viewer-windows-x64-unsigned-trial.msix'
try {
  New-Item -ItemType Directory -Path $stage, (Join-Path $stage 'Assets') -Force | Out-Null
  Copy-Item -Path (Join-Path $source '*') -Destination $stage -Recurse -Force
  foreach ($item in @('musha_viewer.exe', 'musha_c2pa.dll', 'flutter_windows.dll', 'data\app.so', 'Licenses\THIRD_PARTY_LICENSES\INDEX.md', 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll')) {
    if (-not (Test-Path (Join-Path $stage $item) -PathType Leaf)) { throw "Missing staged file: $item" }
  }

  # Temporary logos from the existing icon; final Store artwork is undecided.
  Add-Type -AssemblyName System.Drawing
  $icon = [System.Drawing.Icon]::new((Resolve-Path 'windows\runner\resources\app_icon.ico').Path, 256, 256)
  try {
    $image = $icon.ToBitmap()
    try {
      foreach ($size in @(44, 50, 150)) {
        $bitmap = [System.Drawing.Bitmap]::new($size, $size)
        $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
        try {
          $graphics.Clear([System.Drawing.Color]::Transparent)
          $graphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
          $graphics.DrawImage($image, 0, 0, $size, $size)
          $bitmap.Save((Join-Path $stage "Assets\Logo$size.png"), [System.Drawing.Imaging.ImageFormat]::Png)
        } finally { $graphics.Dispose(); $bitmap.Dispose() }
      }
    } finally { $image.Dispose() }
  } finally { $icon.Dispose() }

  $manifest = @"
<?xml version="1.0" encoding="utf-8"?>
<Package xmlns="http://schemas.microsoft.com/appx/manifest/foundation/windows10"
 xmlns:uap="http://schemas.microsoft.com/appx/manifest/uap/windows10"
 xmlns:rescap="http://schemas.microsoft.com/appx/manifest/foundation/windows10/restrictedcapabilities"
 IgnorableNamespaces="uap rescap">
  <Identity Name="$identity" Publisher="$publisher" Version="$version" ProcessorArchitecture="x64" />
  <Properties><DisplayName>Musha Viewer Trial</DisplayName><PublisherDisplayName>Musha Viewer Trial</PublisherDisplayName><Logo>Assets\Logo50.png</Logo></Properties>
  <Dependencies><TargetDeviceFamily Name="Windows.Desktop" MinVersion="10.0.22000.0" MaxVersionTested="10.0.26100.0" /></Dependencies>
  <Resources><Resource Language="en-us" /></Resources>
  <Applications><Application Id="App" Executable="musha_viewer.exe" EntryPoint="Windows.FullTrustApplication">
    <uap:VisualElements DisplayName="Musha Viewer Trial" Description="Musha Viewer trial package" BackgroundColor="transparent" Square150x150Logo="Assets\Logo150.png" Square44x44Logo="Assets\Logo44.png" />
  </Application></Applications>
  <Capabilities><rescap:Capability Name="runFullTrust" /></Capabilities>
</Package>
"@
  [IO.File]::WriteAllText((Join-Path $stage 'AppxManifest.xml'), $manifest, [Text.UTF8Encoding]::new($false))
  & $makeAppx pack /d $stage /p $package /o
  if ($LASTEXITCODE -ne 0) { throw "MakeAppx pack failed: $LASTEXITCODE" }
  & $makeAppx unpack /p $package /d $unpacked /o
  if ($LASTEXITCODE -ne 0) { throw "MakeAppx unpack failed: $LASTEXITCODE" }
  if (Test-Path (Join-Path $unpacked 'AppxSignature.p7x')) { throw 'Trial package unexpectedly signed' }
  [xml]$actual = Get-Content -Raw (Join-Path $unpacked 'AppxManifest.xml')
  if ($actual.Package.Identity.Name -ne $identity -or $actual.Package.Identity.Publisher -ne $publisher -or
      $actual.Package.Identity.Version -ne $version -or $actual.Package.Identity.ProcessorArchitecture -ne 'x64') {
    throw 'Unexpected unpacked package identity'
  }
  $ns = [Xml.XmlNamespaceManager]::new($actual.NameTable)
  $ns.AddNamespace('f', 'http://schemas.microsoft.com/appx/manifest/foundation/windows10')
  $ns.AddNamespace('r', 'http://schemas.microsoft.com/appx/manifest/foundation/windows10/restrictedcapabilities')
  $app = $actual.SelectSingleNode('/f:Package/f:Applications/f:Application', $ns)
  $capability = $actual.SelectSingleNode('/f:Package/f:Capabilities/r:Capability', $ns)
  if (-not $app -or $app.GetAttribute('Executable') -ne 'musha_viewer.exe' -or
      $app.GetAttribute('EntryPoint') -ne 'Windows.FullTrustApplication' -or
      -not $capability -or $capability.GetAttribute('Name') -ne 'runFullTrust') {
    throw 'Unexpected app entry point or capability'
  }
  foreach ($file in Get-ChildItem $stage -File -Recurse) {
    $relative = [IO.Path]::GetRelativePath($stage, $file.FullName)
    # MakeAppx may reserialize the manifest; its relevant values are checked above.
    if ($relative -eq 'AppxManifest.xml') { continue }
    $copy = Join-Path $unpacked $relative
    if (-not (Test-Path $copy -PathType Leaf) -or (Get-FileHash $copy).Hash -ne (Get-FileHash $file.FullName).Hash) {
      throw "Missing or changed packaged file: $relative"
    }
  }
  Write-Host "Unsigned trial identity: $identity, $publisher, $version, x64"
  Get-FileHash -Algorithm SHA256 $package | Format-List
} finally {
  if (Test-Path $work) { Remove-Item -Recurse -Force $work }
}
