<#
.SYNOPSIS
  Signs the Otzaria-owned PE files of a distribution tree, as listed in components.json.

.DESCRIPTION
  Run it as the LAST modification of the tree: everything that goes into the tree (the
  updater helper, the release stamp, the pinned zstd.exe, ...) must already be there,
  because the tree that is signed and verified here is the tree that is zipped and installed.

  Rules, in this order:
   * Every PE file (MZ/PE header, whatever the extension) is classified through the policy
     BEFORE anything is signed. A PE file that the policy does not list, and a file with an
     executable extension that is not a PE, abort the run: the Otzaria key never signs a
     file nobody declared.
   * Otzaria-owned entries that are unsigned are signed; an entry that already carries the
     Otzaria signature is kept (re-running is harmless); an Otzaria-owned entry that carries
     SOMEONE ELSE'S signature aborts the run (the policy is out of date or the file was
     swapped).
   * Vendor, pinned and engine entries are never touched: tool/signing/windows/verify_signatures.ps1
     enforces their rules (allow-listed vendor signature, pinned SHA-256).
  Prints a report and fails if any file that should have been signed is still unsigned.
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$Root,
  [string]$PolicyFile = (Join-Path $PSScriptRoot 'components.json')
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'component_policy.ps1')
$Root = (Resolve-Path -LiteralPath $Root).Path
$signFile = Join-Path $PSScriptRoot 'sign_file.ps1'
$policy = Read-ComponentPolicy -Path $PolicyFile
$ours = $env:WINDOWS_SIGNING_THUMBPRINT

<<<<<<< upstream/dev
$files = @(Get-ChildItem -LiteralPath $Root -Recurse -File | Where-Object { $Extensions -contains $_.Extension.ToLowerInvariant() })
$toSign = @(); $already = @(); $excluded = @()
foreach ($f in $files) {
  if ($Exclude -contains $f.Name.ToLowerInvariant()) { $excluded += $f; continue }
  $sig = Get-AuthenticodeSignature -LiteralPath $f.FullName
  if ($sig.Status -eq 'NotSigned') { $toSign += $f }
  elseif ($sig.Status -eq 'NotSupportedFileFormat') { throw "$($f.FullName) does not have a verifiable PE format." }
  else { $already += $f }
}
Write-Host "Windows signing in ${Root}: $($files.Count) PE files, $($toSign.Count) to sign, $($already.Count) already signed, $($excluded.Count) excluded"
foreach ($f in $excluded) { Write-Host "  excluded: $($f.FullName.Substring($Root.Length + 1))" }
foreach ($f in $already) { Write-Host "  kept vendor signature: $($f.FullName.Substring($Root.Length + 1))" }
=======
$toSign = @(); $kept = @(); $left = @(); $problems = @()
foreach ($c in @(Get-TreeCandidates -Root $Root -Policy $policy)) {
  if (-not $c.IsPe) {
    $problems += "$($c.Rel) has the executable extension '$($c.File.Extension)' but is not a valid PE file; refusing to sign or skip it"
    continue
  }
  $entry = $policy.Index[$c.Rel]
  if (-not $entry) { $problems += "$($c.Rel) is a PE file that is not listed in components.json; refusing to sign it"; continue }
  if ($entry.Class -ne 'otzaria') { $left += $c; continue }
  $sig = Get-AuthenticodeSignature -LiteralPath $c.File.FullName
  if ($sig.Status -eq 'NotSigned') { $toSign += $c }
  elseif ($sig.SignerCertificate -and $ours -and $sig.SignerCertificate.Thumbprint -eq $ours -and $sig.Status -ne 'HashMismatch') { $kept += $c }
  else { $problems += "$($c.Rel) is Otzaria-owned but already carries another signature or a broken one (status $($sig.Status), signer '$($sig.SignerCertificate.Subject)')" }
}
if ($problems.Count -gt 0) {
  $problems | ForEach-Object { Write-Host "::error::$_" }
  throw "Windows signing aborted: $($problems.Count) file(s) violate components.json, nothing was signed."
}
>>>>>>> f259ec1fc

Write-Host "Windows signing in ${Root}: $($toSign.Count) to sign, $($kept.Count) already signed by Otzaria, $($left.Count) third-party/engine left alone"
foreach ($c in $left) { Write-Host "  left alone ($($policy.Index[$c.Rel].Class)): $($c.Rel)" }
foreach ($c in $kept) { Write-Host "  kept Otzaria signature: $($c.Rel)" }

foreach ($c in $toSign) { & $signFile -Path $c.File.FullName }

$still = @($toSign | Where-Object { (Get-AuthenticodeSignature -LiteralPath $_.File.FullName).Status -eq 'NotSigned' })
if ($still.Count -gt 0) { throw "Still unsigned: $(($still | ForEach-Object { $_.Rel }) -join ', ')" }
exit 0
