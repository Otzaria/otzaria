<#
.SYNOPSIS
  Signs every Otzaria PE file (exe/dll/sys/ocx) in a folder that is not signed yet.

.DESCRIPTION
  Rules, in this order:
   * A file that already carries ANY Authenticode signature is left alone: never
     override a Microsoft, Flutter or other vendor signature.
   * -Exclude names (file names, case-insensitive) are left alone and reported.
     flutter_windows.dll is excluded by the workflow: it is the patched engine
     whose SHA-256 is pinned (PATCHED_FLUTTER_DLL_SHA256) and checked again by
     the release smoke tests.
   * Everything else that is unsigned is signed with the Otzaria certificate.
  Prints a report (signed / already signed / excluded) and fails if any file that
  should have been signed is still unsigned afterwards.
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$Root,
  [string[]]$Exclude = @(),
  [string[]]$Extensions = @('.exe', '.dll', '.sys', '.ocx')
)
$ErrorActionPreference = 'Stop'
$Root = (Resolve-Path -LiteralPath $Root).Path
$signFile = Join-Path $PSScriptRoot 'sign_file.ps1'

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

foreach ($f in $toSign) { & $signFile -Path $f.FullName }

$left = @($toSign | Where-Object { (Get-AuthenticodeSignature -LiteralPath $_.FullName).Status -eq 'NotSigned' })
if ($left.Count -gt 0) { throw "Still unsigned: $($left.Name -join ', ')" }
