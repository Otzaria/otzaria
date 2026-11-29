<#
.SYNOPSIS
  Verifies Authenticode signatures of Otzaria files against authorized identities.

.DESCRIPTION
  For every PE file (-Root) or listed file (-Path):
   * Status HashMismatch / any error other than "untrusted self-signed root" -> failure
     (a file changed after signing, or a broken signature).
   * Signed by an identity in -ExpectedSha256 -> must also carry a timestamp.
   * Signed by someone else -> accepted only when -AllowVendorSignatures is given
     (Microsoft/Flutter files), otherwise failure ("key not expected").
   * Unsigned -> failure, except names in -AllowUnsigned (e.g. flutter_windows.dll).
  A self-signed certificate is not trusted by Windows. -TrustCertificate adds the
  PUBLIC certificate to this machine's Root store for the duration of the run, in an
  isolated CI runner ONLY, so the full chain/trust check is also exercised; it is
  always removed again. Nothing here installs trust on a user's computer.
#>
[CmdletBinding()]
param(
  [string]$Root,
  [string[]]$Path = @(),
  [Parameter(Mandatory)][string[]]$ExpectedSha256,
  [string[]]$AllowUnsigned = @(),
  [switch]$AllowVendorSignatures,
  [string]$TrustCertificate,
  [string[]]$Extensions = @('.exe', '.dll', '.sys', '.ocx')
)
$ErrorActionPreference = 'Stop'
$expected = @($ExpectedSha256 | ForEach-Object { $_.Trim().ToUpperInvariant() } | Where-Object { $_ })
if ($expected.Count -eq 0) { throw 'No expected fingerprint: refusing to verify against an unspecified key.' }

function Get-Sha256([Security.Cryptography.X509Certificates.X509Certificate2]$c) {
  [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($c.RawData)).Replace('-', '')
}

$files = @()
if ($Root) { $files += Get-ChildItem -LiteralPath $Root -Recurse -File | Where-Object { $Extensions -contains $_.Extension.ToLowerInvariant() } }
foreach ($p in $Path) { $files += Get-Item -Path $p }
if ($files.Count -eq 0) { throw 'Nothing to verify.' }

$failures = @(); $ours = 0; $vendor = 0
$trustPath = $null
try {
  if ($TrustCertificate) {
    if ($env:GITHUB_ACTIONS -ne 'true') { throw 'Temporary machine-wide trust is only supported on a CI runner.' }
    $publicCert = Get-PfxCertificate -FilePath $TrustCertificate
    if ($expected -notcontains (Get-Sha256 $publicCert)) { throw 'The temporary trust certificate is not authorized.' }
    $path = "Cert:\LocalMachine\Root\$($publicCert.Thumbprint)"
    if (-not (Test-Path -LiteralPath $path)) {
      $trustPath = $path
      Import-Certificate -FilePath $TrustCertificate -CertStoreLocation Cert:\LocalMachine\Root | Out-Null
    }
  }
  foreach ($f in $files) {
    $sig = Get-AuthenticodeSignature -LiteralPath $f.FullName
    $name = $f.Name
    if ($sig.Status -eq 'NotSigned') {
      if ($AllowUnsigned -contains $name.ToLowerInvariant()) { continue }
      $failures += "$name is not signed"; continue
    }
    if ($sig.Status -eq 'NotSupportedFileFormat') {
      $failures += "$name does not have a verifiable PE format"; continue
    }
    $signer = $sig.SignerCertificate
    $isOurs = $signer -and ($expected -contains (Get-Sha256 $signer))
    if (-not $isOurs) {
      if ($sig.Status -eq 'HashMismatch') { $failures += "$name was modified after signing" }
      elseif ($AllowVendorSignatures -and $sig.Status -eq 'Valid') { $vendor++ }
      else { $failures += "$name is signed by an unexpected key ($($signer.Subject)), status $($sig.Status)" }
      continue
    }
    $ours++
    if ($sig.Status -eq 'HashMismatch') { $failures += "$name was modified after signing"; continue }
    if ($sig.Status -ne 'Valid') {
      # Without -TrustCertificate a self-signed chain is expected to end in an untrusted root;
      # that single condition is accepted, anything else (bad hash, revoked, ...) is not.
      if (-not $TrustCertificate -and $sig.Status -eq 'UnknownError' -and $sig.StatusMessage -match 'not trusted|untrusted') { }
      else { $failures += "$name signature status is $($sig.Status): $($sig.StatusMessage)"; continue }
    }
    if ($null -eq $sig.TimeStamperCertificate) { $failures += "$name has no timestamp" }
  }
} finally {
  if ($trustPath -and (Test-Path -LiteralPath $trustPath)) { Remove-Item -LiteralPath $trustPath -Force }
}
Write-Host "Windows verification: $($files.Count) files, $ours signed by Otzaria, $vendor vendor-signed, $($failures.Count) problems"
if ($failures.Count -gt 0) {
  $failures | ForEach-Object { Write-Host "::error::$_" }
  exit 1
}
# $LASTEXITCODE is $null when no native command ran, and `$null -ne 0` is true: callers test it.
exit 0
