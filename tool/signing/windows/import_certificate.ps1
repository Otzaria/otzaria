<#
.SYNOPSIS
  Imports the Windows code-signing certificate from CI secrets into the user's
  certificate store for this job, and refuses anything but an authorized identity.

.DESCRIPTION
  Reads the PFX (base64) and its password from the environment variables named by
  -PfxBase64Env / -PasswordEnv (never from arguments, never printed). The PFX is
  written to a temp file only for the import and is overwritten and deleted at once.
  The imported key is NOT exportable. The certificate must have the Code Signing
  EKU, be inside its validity window, and its SHA-256 must be in -ExpectedSha256
  (from keys/keyring.json). The thumbprint is published as
  WINDOWS_SIGNING_THUMBPRINT to $env:GITHUB_ENV for the next steps.

  Always pair with remove_certificate.ps1 in an `if: always()` step.
#>
[CmdletBinding()]
param(
  [string]$PfxBase64Env = 'WINDOWS_SIGNING_PFX_BASE64',
  [string]$PasswordEnv = 'WINDOWS_SIGNING_PFX_PASSWORD',
  [Parameter(Mandatory)][string[]]$ExpectedSha256
)
$ErrorActionPreference = 'Stop'

$b64 = [Environment]::GetEnvironmentVariable($PfxBase64Env)
$password = [Environment]::GetEnvironmentVariable($PasswordEnv)
if ([string]::IsNullOrWhiteSpace($b64)) { throw "$PfxBase64Env is not set." }
if ([string]::IsNullOrEmpty($password)) { throw "$PasswordEnv is not set." }
$expected = @($ExpectedSha256 | ForEach-Object { $_.Trim().ToUpperInvariant() } | Where-Object { $_ })
if ($expected.Count -eq 0) { throw 'No authorized Windows signing fingerprint: refusing to import an unspecified key.' }

$tempRoot = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { [IO.Path]::GetTempPath() }
$pfxPath = Join-Path $tempRoot ("sign-" + [Guid]::NewGuid().ToString('N') + '.pfx')
$certificates = [Security.Cryptography.X509Certificates.X509Certificate2Collection]::new()
try {
  try { $pfxBytes = [Convert]::FromBase64String($b64.Trim()) }
  catch { throw "$PfxBase64Env is not valid base64." }
  $certificates.Import($pfxBytes, $password, [Security.Cryptography.X509Certificates.X509KeyStorageFlags]::EphemeralKeySet)
  $identities = @($certificates | Where-Object HasPrivateKey)
  if ($identities.Count -ne 1) { throw 'The PFX must hold exactly one private key.' }
  $cert = $identities[0]
  $eku = @($cert.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.37' } | ForEach-Object { $_.EnhancedKeyUsages.Value })
  if ($eku -notcontains '1.3.6.1.5.5.7.3.3') { throw 'The certificate does not have the Code Signing EKU.' }
  $now = Get-Date
  if ($now -lt $cert.NotBefore -or $now -gt $cert.NotAfter) { throw "The certificate is outside its validity window ($($cert.NotBefore) - $($cert.NotAfter))." }
  $sha256 = $cert.GetCertHashString([Security.Cryptography.HashAlgorithmName]::SHA256)
  if ($expected -notcontains $sha256) { throw "The certificate (SHA-256 $sha256) is not an authorized signing identity." }
  $thumbprint = $cert.Thumbprint
  $expires = $cert.NotAfter.ToString('yyyy-MM-dd')
} finally {
  foreach ($cert in $certificates) { $cert.Dispose() }
}

$store = "Cert:\CurrentUser\My"
$path = "$store\$thumbprint"
if (Test-Path -LiteralPath $path) { throw 'The certificate is already in the store.' }
try {
  if ($env:GITHUB_ENV) {
    "WINDOWS_SIGNING_THUMBPRINT=$thumbprint", "WINDOWS_SIGNING_SHA256=$sha256" |
      Out-File -FilePath $env:GITHUB_ENV -Append -Encoding utf8
  }
  try {
    [IO.File]::WriteAllBytes($pfxPath, $pfxBytes)
    $secure = ConvertTo-SecureString -String $password -AsPlainText -Force
    # No -Exportable: the private key may only be used in the certificate store.
    Import-PfxCertificate -FilePath $pfxPath -CertStoreLocation $store -Password $secure | Out-Null
    if (-not (Get-Item -LiteralPath $path).HasPrivateKey) { throw 'The imported identity has no private key.' }
  } finally {
    if (Test-Path -LiteralPath $pfxPath) {
      $len = (Get-Item -LiteralPath $pfxPath).Length
      try { [IO.File]::WriteAllBytes($pfxPath, (New-Object byte[] $len)) }
      finally { Remove-Item -LiteralPath $pfxPath -Force }
    }
  }
} catch {
  if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -DeleteKey -Force }
  throw
}

Write-Host "Imported signing certificate $sha256 (not after $expires)."
$env:WINDOWS_SIGNING_THUMBPRINT = $thumbprint
