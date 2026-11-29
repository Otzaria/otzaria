<#
.SYNOPSIS
  Extra ISCC arguments that make Inno Setup Authenticode-sign the installer, its setup
  stub and (SignedUninstaller) the uninstaller. Use as:
      & $env:ISCC @(& ./tool/signing/windows/inno_args.ps1) installer\otzaria.iss
  Prints nothing when signing is not enabled (WINDOWS_SIGNING_THUMBPRINT unset), so
  the same command line works for unsigned builds. Fails if signing is wanted
  (-Required) but no certificate was imported.
#>
[CmdletBinding()]
param([switch]$Required)
if ([string]::IsNullOrWhiteSpace($env:WINDOWS_SIGNING_THUMBPRINT)) {
  if ($Required) { throw 'Windows signing is required but no certificate was imported.' }
  return
}
$sign = Join-Path $PSScriptRoot 'sign_file.ps1'
# $q and $f are Inno Setup's own placeholders (quote, file), not PowerShell variables.
'/DSignInstaller=1'
('/Sotzariasign=pwsh.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $q' + $sign + '$q $f')
