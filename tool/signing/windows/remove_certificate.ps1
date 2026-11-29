<#
.SYNOPSIS
  Removes the signing certificate and its key from the store. Safe to run when
  nothing was imported and after a failed job (run it in an `if: always()` step).
#>
[CmdletBinding()]
param([string]$Thumbprint = $env:WINDOWS_SIGNING_THUMBPRINT)
$ErrorActionPreference = 'Continue'
if ([string]::IsNullOrWhiteSpace($Thumbprint)) { Write-Host 'No signing certificate was imported.'; exit 0 }
foreach ($store in 'Cert:\CurrentUser\My', 'Cert:\CurrentUser\Root', 'Cert:\LocalMachine\Root') {
  $path = Join-Path $store $Thumbprint
  if (Test-Path -LiteralPath $path) {
    Remove-Item -LiteralPath $path -DeleteKey -Force -ErrorAction SilentlyContinue
    Write-Host "Removed $Thumbprint from $store"
  }
}
exit 0
