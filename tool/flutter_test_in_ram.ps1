# Runs `flutter test` with its temp directory in RAM. Each test file makes
# flutter write ~440MB of throwaway kernel (.dill) files there; ~1TB per full run.
# Usage: powershell -ExecutionPolicy Bypass -File tool\flutter_test_in_ram.ps1 [flutter test arguments]
# Needs OTZARIA_TEST_TMP on a RAM disk: set it up once with tool\setup_test_ramdisk.ps1.

$tempDir = $null
$root = $env:OTZARIA_TEST_TMP
if (-not $root) { $root = [Environment]::GetEnvironmentVariable('OTZARIA_TEST_TMP', 'User') }

# A full RAM disk fails compilation with confusing errors, so check room for a run first.
if ($root -and (Test-Path -LiteralPath $root -PathType Container) -and
    ([IO.DriveInfo]::new((Resolve-Path -LiteralPath $root).Path).AvailableFreeSpace -ge 2GB)) {
  $tempDir = (New-Item -ItemType Directory -Path (Join-Path $root "flutter_test_$([IO.Path]::GetRandomFileName())")).FullName
  $env:TMP = $tempDir
  $env:TEMP = $tempDir
} else {
  Write-Warning "flutter_test_in_ram: no RAM disk with 2GB free at OTZARIA_TEST_TMP ('$root'), using the regular temp dir. Set it up with tool\setup_test_ramdisk.ps1"
}

$exitCode = 1
try {
  & flutter test @args
  $exitCode = $LASTEXITCODE
} finally {
  if ($tempDir) { Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue }
}
exit $exitCode
