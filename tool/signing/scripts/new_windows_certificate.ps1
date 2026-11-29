<#
.SYNOPSIS
  One-off creation of the self-signed Windows Authenticode certificate for Otzaria.

.DESCRIPTION
  Creates CN=otzaria.org, O=Otzaria Project, C=IL (RSA-3072, SHA-256, Code Signing EKU),
  exports it as PFX (private key, password protected) and CER (public), prints
  the fingerprints, and removes the certificate from the user store again.

  -Test        throw-away certificate with a random password written to the output dir.
  -Production  the password is read from -PasswordFile (first line). Run on a trusted
               machine, by the key owner, never inside CI or an AI session.

  OutDir must be new and OUTSIDE any git checkout. A self-signed certificate is NOT trusted by
  Windows: it identifies the publisher but gives no SmartScreen reputation.

  Files in OutDir: otzaria-windows-signing.pfx, otzaria-windows-signing.cer,
  WINDOWS_SIGNING_PFX_BASE64.txt (for the GitHub secret), fingerprints.txt,
  keyring-entry.json (+ test.password in -Test mode).
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$OutDir,
  [switch]$Test,
  [switch]$Production,
  [string]$PasswordFile,
  [int]$ValidYears = 3
)
$ErrorActionPreference = 'Stop'

if ($Test -eq $Production) { throw 'Choose exactly one of -Test or -Production.' }
# Check the nearest existing ancestor first: never create a key directory inside a repo.
Get-Command git -CommandType Application -ErrorAction Stop | Out-Null
$OutDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutDir)
$probe = [IO.Path]::GetFullPath($OutDir)
while (-not (Test-Path -LiteralPath $probe -PathType Container)) { $probe = Split-Path -Parent $probe }
Push-Location -LiteralPath $probe
try {
  git rev-parse --is-inside-work-tree 2>$null | Out-Null
  if ($LASTEXITCODE -eq 0) { throw "Refusing: $OutDir is inside a git work tree. Choose a directory outside any repository." }
} finally { Pop-Location }
$global:LASTEXITCODE = 0   # git rev-parse fails outside a repo; do not leak that as this script's exit code
if ($Production) {
  if (-not $PasswordFile -or -not (Test-Path -LiteralPath $PasswordFile)) { throw '-Production needs -PasswordFile.' }
  $plain = (Get-Content -LiteralPath $PasswordFile -TotalCount 1)
  if ([string]::IsNullOrWhiteSpace($plain)) { throw 'The password file is empty.' }
} else {
  $bytes = New-Object byte[] 24
  [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
  $plain = [Convert]::ToBase64String($bytes)
}
New-Item -ItemType Directory -Path $OutDir | Out-Null
if ($Test) {
  Set-Content -LiteralPath (Join-Path $OutDir 'test.password') -Value $plain -NoNewline
}
$secure = ConvertTo-SecureString -String $plain -AsPlainText -Force
$label = if ($Test) { 'otzaria.org (TEST)' } else { 'otzaria.org' }

$cert = $null
try {
  $cert = New-SelfSignedCertificate `
    -Type CodeSigningCert `
    -Subject "CN=$(if ($Test) { 'otzaria.org (TEST)' } else { 'otzaria.org' }), O=Otzaria Project, C=IL" `
    -FriendlyName "Otzaria code signing - $label" `
    -KeyAlgorithm RSA -KeyLength 3072 -HashAlgorithm SHA256 `
    -KeyExportPolicy Exportable `
    -NotAfter (Get-Date).AddYears($ValidYears) `
    -CertStoreLocation Cert:\CurrentUser\My

  $pfx = Join-Path $OutDir 'otzaria-windows-signing.pfx'
  $cer = Join-Path $OutDir 'otzaria-windows-signing.cer'
  Export-PfxCertificate -Cert $cert -FilePath $pfx -Password $secure | Out-Null
  Export-Certificate -Cert $cert -FilePath $cer | Out-Null

  $sha256 = (Get-FileHash -Algorithm SHA256 -LiteralPath $cer).Hash
  [IO.File]::WriteAllText((Join-Path $OutDir 'WINDOWS_SIGNING_PFX_BASE64.txt'),
    [Convert]::ToBase64String([IO.File]::ReadAllBytes($pfx)))
  @(
    "subject      $($cert.Subject)",
    "sha256       $sha256",
    "sha1 (thumb) $($cert.Thumbprint)",
    "not after    $($cert.NotAfter.ToString('yyyy-MM-dd'))",
    "mode         $(if ($Test) { 'test' } else { 'production' })"
  ) | Set-Content -LiteralPath (Join-Path $OutDir 'fingerprints.txt')
  $entry = [ordered]@{
    id = "windows-signing-$((Get-Date).Year)-$(if ($Test) { 'test' } else { 'production' })"
    purpose = 'windows'
    fingerprint = $sha256
    sha1Thumbprint = $cert.Thumbprint
    notBefore = $cert.NotBefore.ToString('yyyy-MM-dd')
    notAfter = $cert.NotAfter.ToString('yyyy-MM-dd')
    status = 'active'
    environment = $(if ($Test) { 'test' } else { 'production' })
    file = 'otzaria-windows-signing.cer'
  }
  $entry | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $OutDir 'keyring-entry.json')

  Write-Host "Certificate written to $OutDir"
  Write-Host "  SHA-256 $sha256"
  Write-Host "  not after $($cert.NotAfter.ToString('yyyy-MM-dd'))"
  if ($Production) {
    Write-Host 'Next: store the PFX and its password in encrypted offline backup, set the GitHub secrets,'
    Write-Host 'publish only the .cer, then delete the PFX and the base64 file from this machine.'
  }
} finally {
  # The key lives in the exported files only, not in this machine's certificate store.
  if ($cert) { Remove-Item -LiteralPath "Cert:\CurrentUser\My\$($cert.Thumbprint)" -DeleteKey -Force -ErrorAction SilentlyContinue }
}
