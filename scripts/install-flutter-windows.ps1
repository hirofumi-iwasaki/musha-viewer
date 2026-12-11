# Windows hosted runners include bsdtar, but Git Bash may lack unzip.
$ErrorActionPreference = 'Stop'
$archive = Join-Path $env:RUNNER_TEMP 'flutter_windows_3.47.4-stable.zip'
$expected = '31173300481bd06e377fd55ee84214689648b1817563efd7b450b7b78bdf351a'
curl.exe --fail --location --retry 3 --output $archive 'https://storage.googleapis.com/flutter_infra_release/releases/stable/windows/flutter_windows_3.47.4-stable.zip'
if ($LASTEXITCODE -ne 0 -or (Get-FileHash $archive -Algorithm SHA256).Hash -ne $expected) {
    throw 'Flutter SDK download or SHA-256 verification failed'
}
tar.exe -xf $archive -C $env:RUNNER_TEMP
if ($LASTEXITCODE -ne 0) { throw 'Flutter SDK extraction failed' }
Remove-Item $archive
Join-Path $env:RUNNER_TEMP 'flutter\bin' | Out-File -FilePath $env:GITHUB_PATH -Append
