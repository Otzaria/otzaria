<#
.SYNOPSIS
  Authenticode-signs files with the imported certificate (SignTool, SHA-256,
  RFC 3161 timestamp). Called by sign_tree.ps1 and by Inno Setup's SignTool.

.DESCRIPTION
  A signature without a timestamp stops being valid when the certificate expires,
  so a missing timestamp is a failure, not a downgrade: every configured
  timestamp server is tried (with retries) and the file counts as unsigned if
  none answers. Each signed file is verified before the script returns.
  Requires WINDOWS_SIGNING_THUMBPRINT (set by import_certificate.ps1).
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory, Position = 0, ValueFromRemainingArguments)][string[]]$Path,
  [string[]]$TimestampServers = @('http://timestamp.digicert.com', 'http://timestamp.sectigo.com', 'http://timestamp.globalsign.com/tsa/r6advanced1'),
  [int]$Attempts = 3
)
$ErrorActionPreference = 'Stop'
$thumb = $env:WINDOWS_SIGNING_THUMBPRINT
if ([string]::IsNullOrWhiteSpace($thumb)) { throw 'WINDOWS_SIGNING_THUMBPRINT is not set: import the certificate first.' }

function Find-SignTool {
  if ($env:SIGNTOOL -and (Test-Path -LiteralPath $env:SIGNTOOL)) { return $env:SIGNTOOL }
  $arch = if ([Runtime.InteropServices.RuntimeInformation]::OSArchitecture -eq 'Arm64') { 'arm64' } else { 'x64' }
  $kits = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
  $hit = Get-ChildItem -Path $kits -Filter signtool.exe -Recurse -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -match "\\$arch\\" } |
    Sort-Object { [version]($_.FullName -replace '.*\\bin\\(\d+\.\d+\.\d+\.\d+)\\.*', '$1') } -Descending |
    Select-Object -First 1
  if (-not $hit) { $hit = Get-ChildItem -Path $kits -Filter signtool.exe -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1 }
  if (-not $hit) { throw 'signtool.exe not found (Windows SDK).' }
  return $hit.FullName
}
$signtool = Find-SignTool

foreach ($file in $Path) {
  $file = (Resolve-Path -LiteralPath $file).Path
  $signed = $false
  foreach ($server in $TimestampServers) {
    for ($i = 1; $i -le $Attempts -and -not $signed; $i++) {
      & $signtool sign /fd SHA256 /sha1 $thumb /tr $server /td SHA256 /d 'Otzaria' /du 'https://otzaria.org' $file 2>&1 | Out-Host
      if ($LASTEXITCODE -eq 0) { $signed = $true } else { Start-Sleep -Seconds (2 * $i) }
    }
    if ($signed) { break }
    Write-Warning "Timestamp server $server failed for $([IO.Path]::GetFileName($file))."
  }
  if (-not $signed) { throw "Could not sign and timestamp $file (no timestamp server answered, or signing failed)." }
  $check = Get-AuthenticodeSignature -LiteralPath $file
  # Inno Setup signs temporary files such as uninst.e32.tmp: PowerShell may not recognise the
  # extension. Those are verified through the finished installer instead.
  if ($check.Status -eq 'NotSupportedFileFormat' -and @('.exe', '.dll', '.sys', '.ocx') -notcontains [IO.Path]::GetExtension($file).ToLowerInvariant()) {
    Write-Host "Signed $([IO.Path]::GetFileName($file)) (temporary file: verified through the final installer)"
    continue
  }
  if ($null -eq $check.SignerCertificate -or $check.SignerCertificate.Thumbprint -ne $thumb) {
    throw "$file was not signed by the expected certificate."
  }
  if ($null -eq $check.TimeStamperCertificate) { throw "$file carries no timestamp." }
  if ($check.Status -in 'HashMismatch', 'NotSigned', 'NotSupportedFileFormat') { throw "$file failed verification after signing: $($check.Status)" }
  Write-Host "Signed $([IO.Path]::GetFileName($file))"
}
