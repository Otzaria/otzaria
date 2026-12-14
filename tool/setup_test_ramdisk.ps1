# One-time Windows setup for tool\flutter_test_in_ram.ps1, run from an administrator shell.
# Installs AIM Toolkit, mounts a dynamic RAM disk at every startup (memory is taken only while
# files are on it) and sets the user variable OTZARIA_TEST_TMP to it.
# Usage: powershell -ExecutionPolicy Bypass -File tool\setup_test_ramdisk.ps1 [-Package AIMtk.zip|folder] [-Drive R] [-SizeGB 4]
param([string]$Package, [char]$Drive = 'R', [int]$SizeGB = 4)
$ErrorActionPreference = 'Stop'

$principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  throw 'Run this script from an administrator shell'
}

$toolkit = "$env:ProgramFiles\AIM Toolkit"
if (-not (Test-Path "$toolkit\RamDiskUI.exe")) {
  $work = Join-Path $env:TEMP "aimtk_setup_$PID"
  New-Item -ItemType Directory -Force $work | Out-Null
  if (-not $Package) {
    $Package = "$work\AIMtk.zip"
    Invoke-WebRequest 'https://sourceforge.net/projects/aim-toolkit/files/latest/download' -OutFile $Package `
      -UserAgent 'curl/8' -UseBasicParsing
  }
  if (-not (Test-Path $Package -PathType Container)) {
    # A filtering proxy answers with an HTML block page instead of the archive.
    if ([Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($Package), 0, 2) -ne 'PK') {
      throw "Not a zip file: $Package. Download AIMtk.zip from https://sourceforge.net/projects/aim-toolkit/ and pass -Package"
    }
    Expand-Archive $Package "$work\zip" -Force
    $Package = "$work\zip"
  }
  $cab = Get-ChildItem $Package -Recurse -Filter files.cab | Select-Object -First 1
  if (-not $cab) { throw "files.cab not found in $Package" }
  & extrac32.exe /e /l "$work\files" $cab.FullName | Out-Null
  Start-Process "$work\files\config.exe" -Wait -ArgumentList '/fullsilent', '/mountimg:0', '/menu_entries:0', '/shortcuts_desktop:0'
  Remove-Item $work -Recurse -Force
  if (-not (Test-Path "$toolkit\RamDiskUI.exe")) { throw 'AIM Toolkit installation failed' }
}

# The values RamDiskUI writes for: NTFS, dynamic memory (virtual), launch at startup, no TEMP folder.
$settings = @{
  DriveSize = $SizeGB; Unit = 2; Dynamic = 1; WantedDrive = [int]$Drive; FileSystem = 0; WinBoot = 1
  TempFolder = 0; Cluster = 0; QuickFormat = 0; Awealloc = 0; Removable = 0; SectorSize = 512
  DynMethod = 0; CleanRatio = 10; CleanTimer = 10; MaxActivity = 10; BlockSize = 20; RDUseMP = 0
  SyncFlags = 6; RDMountCurrent = 1; RunShellHWDetection = 1
}
$key = 'HKLM:\SOFTWARE\AIM-tk'
if (-not (Test-Path $key)) { New-Item $key | Out-Null }
foreach ($name in $settings.Keys) { Set-ItemProperty $key $name $settings[$name] -Type DWord }
foreach ($name in 'RDMountPoint', 'RunObject', 'ImageFile') { Set-ItemProperty $key $name '' -Type String }
Set-ItemProperty $key Label 'RamDisk' -Type String

if (-not (Get-Service AIMtkRD -ErrorAction SilentlyContinue)) {
  New-Service AIMtkRD -BinaryPathName "`"$toolkit\RamDiskUI.exe`" SVC" -DisplayName 'AIM Toolkit RamDisk starter' `
    -Description 'Mounts a RamDisk at system startup.' -StartupType Automatic -DependsOn phdskmnt | Out-Null
}

# The service mounts the disk and exits, so it reports as stopped either way.
if (-not (Test-Path "${Drive}:\")) { & sc.exe start AIMtkRD | Out-Null }
for ($i = 0; $i -lt 30 -and -not (Test-Path "${Drive}:\"); $i++) { Start-Sleep 1 }
if (-not (Test-Path "${Drive}:\")) { throw "${Drive}: did not appear. Restart Windows (the driver may need it) and run this script again" }

[Environment]::SetEnvironmentVariable('OTZARIA_TEST_TMP', "${Drive}:\", 'User')
"Ready: ${Drive}:\ (dynamic, up to $SizeGB GB). Open a new shell so OTZARIA_TEST_TMP is set."
