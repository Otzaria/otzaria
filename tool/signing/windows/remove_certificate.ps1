<#
.SYNOPSIS
  Removes the signing certificate and its key from the store. Safe to run when
  nothing was imported and after a failed job (run it in an `if: always()` step).
#>
[CmdletBinding()]
param([string]$Thumbprint = $env:WINDOWS_SIGNING_THUMBPRINT)
$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($Thumbprint)) { Write-Host 'No signing certificate was imported.'; exit 0 }
$path = "Cert:\CurrentUser\My\$Thumbprint"
if (Test-Path -LiteralPath $path) {
  Remove-Item -LiteralPath $path -DeleteKey -Force
  Write-Host "Removed $Thumbprint from Cert:\CurrentUser\My"
}
exit 0
