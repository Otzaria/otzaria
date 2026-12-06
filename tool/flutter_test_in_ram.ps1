# Runs `flutter test` with its temp directory in RAM. Each test file makes
# flutter write ~440MB of throwaway kernel (.dill) files there; ~1TB per full run.
# Windows has no built-in RAM disk: this needs ImDisk and an administrator shell.
# Usage: powershell -ExecutionPolicy Bypass -File tool\flutter_test_in_ram.ps1 [flutter test arguments]

function Test-Admin {
  ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
}

$drive = $null
if ((Get-Command imdisk.exe -ErrorAction SilentlyContinue) -and (Test-Admin)) {
  $used = (Get-PSDrive -PSProvider FileSystem).Name
  $letter = 90..68 | ForEach-Object { [string][char]$_ } | Where-Object { $used -notcontains $_ } |
    Select-Object -First 1
  if ($letter) {
    & imdisk.exe -a -s 4G -m "${letter}:" -p "/fs:ntfs /q /y" | Out-Null
    if ($LASTEXITCODE -eq 0) { $drive = "${letter}:" }
  }
}

if ($drive) {
  $env:TMP = "$drive\"
  $env:TEMP = "$drive\"
} else {
  Write-Warning 'flutter_test_in_ram: no RAM disk (needs ImDisk and an administrator shell), using the regular temp dir'
}

$exitCode = 1
try {
  & flutter test @args
  $exitCode = $LASTEXITCODE
} finally {
  # -D forces removal even if an orphaned flutter_tester still holds a file.
  if ($drive) { & imdisk.exe -D -m $drive | Out-Null }
}
exit $exitCode
