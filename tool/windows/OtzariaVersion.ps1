<#
.SYNOPSIS
  The one rule that turns an Otzaria version into Windows VERSIONINFO values.
  Dot-source it: . ./tool/windows/OtzariaVersion.ps1

.DESCRIPTION
  Inputs (the official sources, both already used by the release):
    pubspec.yaml version       major.minor.patch+code   e.g. 0.9.98+99803
    release tag (-ReleaseTag)  major.minor.patch[.hotfix]+run   e.g. 0.9.98.3+809

  Numeric fields (FILEVERSION / PRODUCTVERSION / Inno VersionInfoVersion):
    major.minor.patch.hotfix, each at most 65535.
    hotfix = the fourth part of a tag; for a pubspec version it is
    code - (major*1000000 + minor*10000 + patch*100) (tool/version/update_version),
    valid 0..99; any other build number gives hotfix 0 with a warning.
  A build number is never put into a numeric field: it exceeds 16 bits, and wrapping or
  truncating it would corrupt version comparison.

  Text fields (FileVersion / ProductVersion / ProductTextVersion): the version as given,
  build number included.

  windows/product_identity.cmake implements the same rule for the C++ binaries;
  test/installer/product_identity_version_test.dart runs both against one table.
#>

function ConvertTo-OtzariaWindowsVersion {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory = $true)][string]$Version,
    # A release tag: the number after '+' is the CI run number, not a version code.
    [switch]$ReleaseTag
  )

  if ($Version -notmatch '^(\d+)\.(\d+)\.(\d+)(?:\.(\d+))?(?:\+(\d+))?$') {
    throw "Version must be major.minor.patch[.hotfix][+build]: $Version"
  }
  $major = [int64]$Matches[1]; $minor = [int64]$Matches[2]; $patch = [int64]$Matches[3]
  foreach ($part in @($major, $minor, $patch)) {
    if ($part -gt 65535) { throw "Version part $part does not fit a 16-bit VERSIONINFO field: $Version" }
  }
  $hasHotfixPart = $Matches[4] -ne $null -and $Matches[4] -ne ''
  $hasBuild = $Matches[5] -ne $null -and $Matches[5] -ne ''
  if ($hasHotfixPart) {
    $hotfix = [int64]$Matches[4]
    if ($hotfix -gt 99) { throw "Hotfix $hotfix is outside 0..99: $Version" }
  } elseif ($hasBuild -and -not $ReleaseTag) {
    $hotfix = [int64]$Matches[5] - ($major * 1000000 + $minor * 10000 + $patch * 100)
    if ($hotfix -lt 0 -or $hotfix -gt 99) {
      Write-Warning "Build number $($Matches[5]) is not the version code of $major.$minor.$patch; hotfix field set to 0"
      $hotfix = 0
    }
  } else {
    $hotfix = 0
  }
  [pscustomobject][ordered]@{
    Major   = [int]$major
    Minor   = [int]$minor
    Patch   = [int]$patch
    Hotfix  = [int]$hotfix
    Numeric = "$major.$minor.$patch.$hotfix"
    Text    = $Version
  }
}

function Get-OtzariaPubspecVersion {
  [CmdletBinding()]
  param([string]$PubspecPath = (Join-Path $PSScriptRoot '..\..\pubspec.yaml'))
  $line = Select-String -LiteralPath $PubspecPath -Pattern '^version:\s*(\S+)' | Select-Object -First 1
  if (-not $line) { throw "No version in $PubspecPath" }
  $line.Matches[0].Groups[1].Value
}

# ISCC reads these through GetEnv(): a /D value with '+' or spaces is mangled by pwsh quoting.
function Set-OtzariaVersionEnvironment {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory = $true)][string]$Version,
    [switch]$ReleaseTag
  )
  $resolved = ConvertTo-OtzariaWindowsVersion -Version $Version -ReleaseTag:$ReleaseTag
  $env:OTZARIA_VERSION_TEXT = $resolved.Text
  $env:OTZARIA_VERSION_NUMERIC = $resolved.Numeric
  $resolved
}
