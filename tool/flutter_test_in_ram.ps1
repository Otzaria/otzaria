# Runs `flutter test` with its temp directory in RAM. Each test file makes
# flutter write ~440MB of throwaway kernel (.dill) files there; ~1TB per full run.
# Usage: powershell -ExecutionPolicy Bypass -File tool\flutter_test_in_ram.ps1 [flutter test arguments]
#
# Windows has no built-in RAM disk. Uses, in order:
# 1. OTZARIA_TEST_TMP: a folder on a RAM disk mounted once (AIM Toolkit). No admin; parallel runs share it.
# 2. An administrator shell with aim_ll.exe (AIM Toolkit) or imdisk.exe: a 4GB RAM disk for this run.

function Test-Admin {
  ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
}

$tempDir = $null
$drive = $null
$tool = $null

if ($env:OTZARIA_TEST_TMP) {
  $root = $env:OTZARIA_TEST_TMP
  # A full RAM disk fails compilation with confusing errors, so check room for a run first.
  if ((Test-Path -LiteralPath $root -PathType Container) -and
      ([IO.DriveInfo]::new((Resolve-Path -LiteralPath $root).Path).AvailableFreeSpace -ge 2GB)) {
    $tempDir = (New-Item -ItemType Directory -Path (Join-Path $root "flutter_test_$([IO.Path]::GetRandomFileName())")).FullName
  } else {
    Write-Warning "flutter_test_in_ram: OTZARIA_TEST_TMP ($root) does not exist or has less than 2GB free"
  }
} elseif (Test-Admin) {
  $tool = 'aim_ll.exe', 'imdisk.exe' | Where-Object { Get-Command $_ -ErrorAction SilentlyContinue } |
    Select-Object -First 1
  $used = (Get-PSDrive -PSProvider FileSystem).Name
  $letter = 90..68 | ForEach-Object { [string][char]$_ } | Where-Object { $used -notcontains $_ } |
    Select-Object -First 1
  if ($tool -and $letter) {
    # Physical memory (AWEAlloc driver) never reaches the pagefile; vm memory can, under memory pressure.
    foreach ($memory in @('-t', 'file', '-o', 'awe'), @('-t', 'vm')) {
      & $tool -a @memory -s 4G -m "${letter}:" -p "/fs:ntfs /q /y" | Out-Null
      if ($LASTEXITCODE -eq 0) {
        $drive = "${letter}:"
        $tempDir = "$drive\"
        break
      }
    }
  }
}

if ($tempDir) {
  $env:TMP = $tempDir
  $env:TEMP = $tempDir
} else {
  Write-Warning 'flutter_test_in_ram: no RAM disk (set OTZARIA_TEST_TMP, see AGENTS.md), using the regular temp dir'
}

$exitCode = 1
try {
  & flutter test @args
  $exitCode = $LASTEXITCODE
} finally {
  # -D forces removal even if an orphaned flutter_tester still holds a file.
  if ($drive) {
    & $tool -D -m $drive | Out-Null
  } elseif ($tempDir) {
    Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
  }
}
exit $exitCode
