<#
.SYNOPSIS
  Verifies Authenticode signatures of Otzaria files against the component policy.

.DESCRIPTION
  Two modes.

  -Root <dir> (a distribution or installed tree) -ExpectedSha256 <fingerprints>
      Every PE file of the tree (recognised by its MZ/PE header, not by its extension) is
      looked up in components.json and must satisfy the rule of ITS class:
        otzaria  carries the Otzaria signature (a fingerprint in -ExpectedSha256), valid,
                 timestamped, and not modified since; a vendor's valid signature is NOT
                 accepted for an Otzaria-owned file, and neither is "unsigned".
        vendor   valid signature by one of the allow-listed subjects of that entry, and not
                 re-signed by Otzaria.
        pinned   unsigned third-party file whose SHA-256 equals the pin.
        engine   the patched flutter_windows.dll: SHA-256 equals -EngineSha256 (default:
                 the environment variable the policy names, PATCHED_FLUTTER_DLL_SHA256).
      Failures: a PE file listed nowhere, a file with an executable extension that is not a
      PE (corrupt, truncated, replaced: it is never silently skipped), a missing required
      component, or any rule above broken.

  -Path <files> -ExpectedSha256 <fingerprints>
      Installers, the uninstaller and other single files: each must be a PE signed by Otzaria.

  A self-signed certificate is not trusted by Windows. -TrustCertificate adds the PUBLIC
  certificate to this machine's Root store for the duration of the run, in an isolated CI
  runner ONLY, so the full chain/trust check is also exercised; it is always removed again.
  Without it the single accepted non-Valid status is the untrusted self-signed root.
  Nothing here installs trust on a user's computer.
#>
[CmdletBinding()]
param(
  [string]$Root,
  [string[]]$Path = @(),
  [Parameter(Mandatory)][string[]]$ExpectedSha256,
  [string]$PolicyFile = (Join-Path $PSScriptRoot 'components.json'),
  [string]$EngineSha256,
  [string]$TrustCertificate
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'component_policy.ps1')

$expected = @($ExpectedSha256 | ForEach-Object { $_.Trim().ToUpperInvariant() } | Where-Object { $_ })
if ($expected.Count -eq 0) { throw 'No expected fingerprint: refusing to verify against an unspecified key.' }
if (-not $Root -and $Path.Count -eq 0) { throw 'Nothing to verify: give -Root or -Path.' }

function Get-OtzariaSignatureProblem {
  # $null when the file carries a valid Otzaria signature with a timestamp, else the reason.
  param($Sig, [string]$Name)
  if ($Sig.Status -eq 'NotSigned') { return "$Name is not signed (it must carry the Otzaria signature)" }
  $signer = $Sig.SignerCertificate
  if (-not $signer) { return "$Name has no readable signature (status $($Sig.Status): $($Sig.StatusMessage))" }
  if ($expected -notcontains (Get-SignerSha256 $signer)) {
    return "$Name is signed by $($signer.Subject), not by the Otzaria identity (status $($Sig.Status)); only the Otzaria signature is accepted for it"
  }
  if ($Sig.Status -eq 'HashMismatch') { return "$Name was modified after signing" }
  if ($Sig.Status -ne 'Valid') {
    # Without -TrustCertificate a self-signed chain is expected to end in an untrusted root;
    # that single condition is accepted, anything else (bad hash, revoked, ...) is not.
    if (-not $TrustCertificate -and $Sig.Status -eq 'UnknownError' -and $Sig.StatusMessage -match 'not trusted|untrusted') { }
    else { return "$Name signature status is $($Sig.Status): $($Sig.StatusMessage)" }
  }
  if ($null -eq $Sig.TimeStamperCertificate) { return "$Name has no timestamp" }
  return $null
}

<<<<<<< upstream/dev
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
=======
$trusted = $null
if ($TrustCertificate) {
  $trusted = Import-Certificate -FilePath $TrustCertificate -CertStoreLocation Cert:\LocalMachine\Root
}

$failures = New-Object System.Collections.Generic.List[string]
$counts = @{ otzaria = 0; vendor = 0; pinned = 0; engine = 0; files = 0 }
try {
  if ($Root) {
    $rootFull = (Resolve-Path -LiteralPath $Root).Path
    $policy = Read-ComponentPolicy -Path $PolicyFile
    $seen = @{}
    foreach ($c in @(Get-TreeCandidates -Root $rootFull -Policy $policy)) {
      $counts.files++
      $rel = $c.Rel
      $seen[$rel] = $true
      if (-not $c.IsPe) {
        $failures.Add("$rel has the executable extension '$($c.File.Extension)' but is not a valid PE file (corrupt, truncated or replaced); it is not skipped")
        continue
      }
      $entry = $policy.Index[$rel]
      if (-not $entry) {
        $failures.Add("$rel is a PE file that is in neither the Otzaria-owned nor the third-party list of components.json")
        continue
      }
      switch ($entry.Class) {
        'otzaria' {
          $sig = Get-AuthenticodeSignature -LiteralPath $c.File.FullName
          $problem = Get-OtzariaSignatureProblem -Sig $sig -Name $rel
          if ($problem) { $failures.Add($problem) } else { $counts.otzaria++ }
        }
        'vendor' {
          $sig = Get-AuthenticodeSignature -LiteralPath $c.File.FullName
          if ($sig.Status -eq 'NotSigned') { $failures.Add("$rel is a vendor component but is not signed"); break }
          if ($sig.SignerCertificate -and ($expected -contains (Get-SignerSha256 $sig.SignerCertificate))) {
            $failures.Add("$rel is listed as vendor-signed but carries the Otzaria signature (policy and build disagree)"); break
          }
          if ($sig.Status -ne 'Valid') { $failures.Add("$rel vendor signature status is $($sig.Status): $($sig.StatusMessage)"); break }
          $subject = $sig.SignerCertificate.Subject
          if (-not (Test-SubjectAllowed -Subject $subject -Allowed (Get-EntrySubjects -Policy $policy -Entry $entry.Entry))) {
            $failures.Add("$rel is signed by '$subject', which is not an allow-listed subject for it"); break
          }
          $counts.vendor++
        }
        'pinned' {
          $actual = (Get-FileHash -LiteralPath $c.File.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
          $pin = ([string]$entry.Entry.sha256).ToLowerInvariant()
          if ($actual -ne $pin) { $failures.Add("$rel differs from its pinned SHA-256 (pinned $pin, found $actual)") } else { $counts.pinned++ }
        }
        'engine' {
          $pin = $EngineSha256
          if ([string]::IsNullOrWhiteSpace($pin) -and $entry.Entry.sha256FromEnv) { $pin = [Environment]::GetEnvironmentVariable([string]$entry.Entry.sha256FromEnv) }
          if ([string]::IsNullOrWhiteSpace($pin)) { $failures.Add("$rel is present but no pinned engine SHA-256 was given (-EngineSha256 or `$env:$($entry.Entry.sha256FromEnv))"); break }
          $actual = (Get-FileHash -LiteralPath $c.File.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
          if ($actual -ne $pin.Trim().ToLowerInvariant()) { $failures.Add("$rel is not the pinned patched engine (pinned $($pin.Trim().ToLowerInvariant()), found $actual)") } else { $counts.engine++ }
        }
      }
    }
    foreach ($e in $policy.Index.Values) {
      if ($e.Entry.PSObject.Properties['required'] -and $e.Entry.required -and -not $seen.ContainsKey($e.Path)) {
        $failures.Add("$($e.Path) is a required component but is missing from the tree")
      }
>>>>>>> f259ec1fc
    }
    if ($counts.files -eq 0) { $failures.Add('the tree contains no PE file at all') }
  }

  foreach ($p in $Path) {
    $items = @(Get-Item -Path $p)
    if ($items.Count -eq 0) { $failures.Add("$p matched no file"); continue }
    foreach ($f in $items) {
      $counts.files++
      if (-not (Test-PeHeader -Path $f.FullName)) { $failures.Add("$($f.Name) is not a valid PE file"); continue }
      $sig = Get-AuthenticodeSignature -LiteralPath $f.FullName
      $problem = Get-OtzariaSignatureProblem -Sig $sig -Name $f.Name
      if ($problem) { $failures.Add($problem) } else { $counts.otzaria++ }
    }
  }
} finally {
  if ($trustPath -and (Test-Path -LiteralPath $trustPath)) { Remove-Item -LiteralPath $trustPath -Force }
}

Write-Host "Windows verification: $($counts.files) files; $($counts.otzaria) signed by Otzaria, $($counts.vendor) vendor-signed (allow-listed), $($counts.pinned) hash-pinned, $($counts.engine) pinned engine; $($failures.Count) problems"
if ($failures.Count -gt 0) {
  $failures | ForEach-Object { Write-Host "::error::$_" }
  exit 1
}
# $LASTEXITCODE is $null when no native command ran, and `$null -ne 0` is true: callers test it.
exit 0
