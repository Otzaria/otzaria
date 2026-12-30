<#
.SYNOPSIS
  Copies the Visual C++ runtime DLLs that ship beside otzaria.exe into installer\vcredist\<arch>.

.DESCRIPTION
  The one list of these DLLs, for the release jobs, the integration build and the identity check.
  windows\CMakeLists.txt installs the folder into the Release tree, so the ZIP, the installers
  and the MSIX all carry them.

  Each DLL comes from System32 when the copy there is built for the target, otherwise from the
  redistributable folder of the installed Visual Studio. A DLL found in neither fails the build:
  without it a native library would not load on a machine that has no VC++ Redistributable.
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][ValidateSet('x64', 'arm64')][string]$Arch,
  [Parameter(Mandatory)][string]$Destination,
  [string]$SystemDirectory = (Join-Path "$env:SystemRoot" 'System32'),
  # VC\Redist\MSVC of a Visual Studio; found with vswhere when not given.
  [string]$RedistRoot,
  # Writes the name, version, SHA-256 and source of every DLL to this JSON file.
  [string]$Evidence
)
$ErrorActionPreference = 'Stop'

$names = @(
  'msvcp140.dll', 'msvcp140_1.dll', 'msvcp140_2.dll', 'msvcp140_atomic_wait.dll', 'msvcp140_codecvt_ids.dll',
  'vcruntime140.dll', 'vcruntime140_threads.dll', 'concrt140.dll', 'vccorlib140.dll',
  'vcomp140.dll' # OpenMP, imported by the search engine
)
# vcruntime140_1.dll exists for x64 only; an ARM64 System32 holds its x64 copy.
if ($Arch -eq 'x64') { $names += 'vcruntime140_1.dll' }
# ARM64X (0xA64E) also loads into an ARM64 process.
$machines = if ($Arch -eq 'x64') { @(0x8664) } else { @(0xAA64, 0xA64E) }

function Get-PeMachine([string]$Path) {
  $bytes = [IO.File]::ReadAllBytes($Path)
  if ($bytes.Length -lt 64 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A) { return 0 }
  $offset = [BitConverter]::ToInt32($bytes, 60)
  if ($offset -lt 0 -or $offset + 6 -gt $bytes.Length -or [BitConverter]::ToUInt32($bytes, $offset) -ne 0x4550) { return 0 }
  return [BitConverter]::ToUInt16($bytes, $offset + 4)
}

function Get-RedistRoot {
  if ($RedistRoot) { return $RedistRoot }
  $vswhere = Join-Path "${env:ProgramFiles(x86)}" 'Microsoft Visual Studio\Installer\vswhere.exe'
  if (-not (Test-Path -LiteralPath $vswhere)) { return $null }
  $installation = & $vswhere -latest -products '*' -property installationPath | Select-Object -First 1
  if ($installation) { Join-Path $installation 'VC\Redist\MSVC' }
}

function Get-Candidates([string]$Name) {
  Join-Path $SystemDirectory $Name
  $root = Get-RedistRoot
  if (-not $root -or -not (Test-Path -LiteralPath $root)) { return }
  Get-ChildItem -LiteralPath $root -Directory | Where-Object Name -Match '^\d+(\.\d+)+$' |
    Sort-Object { [version]$_.Name } -Descending | ForEach-Object {
      $folder = Join-Path $_.FullName $Arch
      if (Test-Path -LiteralPath $folder) {
        Get-ChildItem -LiteralPath $folder -Directory -Filter 'Microsoft.VC*' | Sort-Object Name |
          ForEach-Object { Join-Path $_.FullName $Name }
      }
    }
}

New-Item -ItemType Directory -Path $Destination -Force | Out-Null
$records = @()
$missing = @()
foreach ($name in $names) {
  $source = Get-Candidates $name | Where-Object {
    (Test-Path -LiteralPath $_ -PathType Leaf) -and (Get-PeMachine $_) -in $machines
  } | Select-Object -First 1
  if (-not $source) { $missing += $name; continue }
  $target = Join-Path $Destination $name
  Copy-Item -LiteralPath $source -Destination $target -Force
  $version = (Get-Item -LiteralPath $target).VersionInfo.FileVersion
  Write-Host "  $name (v$version) from $source"
  $records += [ordered]@{
    file = $name; version = $version; source = $source
    sha256 = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash.ToLowerInvariant()
  }
}
if ($missing) {
  throw "VC++ runtime DLLs for $Arch not found in $SystemDirectory or in the redistributable folder of Visual Studio: $($missing -join ', ')"
}
if ($Evidence) { ConvertTo-Json -InputObject $records -Depth 4 | Set-Content -LiteralPath $Evidence -Encoding utf8 }
Write-Host "$($records.Count) VC++ runtime DLLs staged in $Destination"
