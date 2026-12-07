<#
.SYNOPSIS
  Puts the pinned third-party tools (zstd.exe, 7za.exe) into a folder: exact versions, every
  download checked against the SHA-256 recorded in components.json, never "latest".

.DESCRIPTION
  One source of truth for the x64 job, the ARM64 job (which uses the x64 zstd.exe under
  emulation) and the FULL installers. The policy file lists, per tool, the release URL
  (version inside it), the SHA-256 of the downloaded archive, the member to extract and the
  SHA-256 of the extracted executable. Anything that does not match is deleted and the
  script fails: a swapped release asset or a tampered download never reaches a tree.

  Tools staged into the distribution tree (zstd.exe) must be staged BEFORE
  tool/signing/windows/sign_tree.ps1 and verify_signatures.ps1 run: components.json pins
  zstd.exe as an unsigned third-party file, and the verifier enforces that pin.

  7-Zip's 7za.exe comes inside a .7z; the bootstrap 7zr.exe (also pinned) unpacks it. 7za.exe
  is only an installer payload (extracted to {tmp} by the FULL installer): it never lands in
  the install tree.
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$Destination,
  [string[]]$Tool = @('zstd.exe'),
  [string]$PolicyFile = (Join-Path $PSScriptRoot 'components.json'),
  [switch]$VerifyOnly,
  [string]$Work = $(if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { [IO.Path]::GetTempPath() })
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$policy = Get-Content -LiteralPath $PolicyFile -Raw | ConvertFrom-Json
if (-not $VerifyOnly) { New-Item -ItemType Directory -Force -Path $Destination | Out-Null }
$Destination = (Resolve-Path -LiteralPath $Destination).Path
$stage = Join-Path $Work ('third-party-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $stage | Out-Null

function Get-Sha256Hex([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }

function Get-Pinned([string]$Url, [string]$Sha256, [string]$Out) {
  if ($Url -match '/latest(/|$)') { throw "Refusing an unpinned URL: $Url" }
  if ($Url -notlike 'https://github.com/*/releases/download/*') { throw "Unexpected download source: $Url" }
  for ($attempt = 1; ; $attempt++) {
    try { Invoke-WebRequest -Uri $Url -OutFile $Out -UseBasicParsing -TimeoutSec 180; break }
    catch {
      if ($attempt -ge 3) { throw "Cannot download ${Url}: $_" }
      Write-Host "Download attempt $attempt failed ($_); retrying..."
      Start-Sleep -Seconds (5 * $attempt)
    }
  }
  $actual = Get-Sha256Hex $Out
  if ($actual -ne $Sha256.ToLowerInvariant()) {
    Remove-Item -LiteralPath $Out -Force
    throw "SHA-256 mismatch for ${Url}: pinned $Sha256, downloaded $actual. The release asset is not the pinned one."
  }
  Write-Host "  verified $([IO.Path]::GetFileName($Out)) ($actual)"
}

try {
  foreach ($name in $Tool) {
    $spec = @($policy.thirdParty.installerPayload | Where-Object { $_.name -eq $name })
    if ($spec.Count -ne 1) { throw "components.json has no installerPayload entry for '$name'." }
    $spec = $spec[0]
    if ($VerifyOnly) {
      # -VerifyOnly: files that were staged earlier (for example handed between jobs as an artifact).
      $file = Join-Path $Destination $name
      if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "$file is missing." }
      $actual = Get-Sha256Hex $file
      if ($actual -ne ([string]$spec.sha256).ToLowerInvariant()) { throw "$file has SHA-256 $actual, but $($spec.sha256) is pinned." }
      Write-Host "  $name matches its pin ($actual)"
      continue
    }
    Write-Host "Staging $name $($spec.version)"
    $dir = Join-Path $stage $name
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $archive = Join-Path $dir ([IO.Path]::GetFileName($spec.archive.url))
    Get-Pinned -Url $spec.archive.url -Sha256 $spec.archive.sha256 -Out $archive

    $unpacked = Join-Path $dir 'unpacked'
    if ($archive.EndsWith('.zip')) {
      Expand-Archive -LiteralPath $archive -DestinationPath $unpacked -Force
    } elseif ($archive.EndsWith('.7z')) {
      $bootstrap = Join-Path $dir 'bootstrap.exe'
      Get-Pinned -Url $spec.bootstrap.url -Sha256 $spec.bootstrap.sha256 -Out $bootstrap
      & $bootstrap x $archive "-o$unpacked" -y | Out-Null
      if ($LASTEXITCODE -ne 0) { throw "Failed to unpack $archive (exit $LASTEXITCODE)." }
    } else { throw "Unsupported archive type: $archive" }

    $member = Join-Path $unpacked ($spec.archive.member -replace '/', '\')
    if (-not (Test-Path -LiteralPath $member -PathType Leaf)) { throw "$($spec.archive.member) is not inside $archive." }
    $actual = Get-Sha256Hex $member
    if ([string]$spec.sha256 -notmatch '^[0-9a-f]{64}$') {
      throw "components.json does not pin the extracted $name yet. Its SHA-256 is $actual (archive verified): pin it in installerPayload."
    }
    if ($actual -ne ([string]$spec.sha256).ToLowerInvariant()) {
      throw "$name extracted from the verified archive has SHA-256 $actual, but $($spec.sha256) is pinned."
    }
    Copy-Item -LiteralPath $member -Destination (Join-Path $Destination $name) -Force
    Write-Host "  staged $name -> $Destination ($actual)"
  }
} finally {
  Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
}
exit 0
