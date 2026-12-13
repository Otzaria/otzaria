<#
  Helpers for .github/workflows/signing_install_windows.yml: silent install / uninstall of a
  really compiled installer and verification of what ended up on disk against the component
  policy. CI only; dot-source it:  . tool/signing/tests/windows_install_helpers.ps1
#>
$ErrorActionPreference = 'Stop'
$script:WinDir = Join-Path $PSScriptRoot '..\windows'

function Invoke-Setup {
  # Runs an Inno installer/uninstaller and waits for THAT process only (-Wait would also wait for
  # an application the installer launches at the end).
  param([Parameter(Mandatory)][string]$Exe, [string[]]$Arguments = @(), [int]$TimeoutSec = 900)
  $p = Start-Process -FilePath $Exe -ArgumentList $Arguments -PassThru
  if (-not $p.WaitForExit($TimeoutSec * 1000)) { try { $p.Kill() } catch {}; throw "$Exe did not finish in $TimeoutSec s" }
  if ($p.ExitCode -ne 0) { throw "$Exe exited with $($p.ExitCode)" }
}

function Stop-AppUnder {
  # An installer may launch the app at the end of a silent install; it would hold the files.
  param([Parameter(Mandatory)][string]$Dir)
  $full = [IO.Path]::GetFullPath($Dir)
  for ($i = 0; $i -lt 10; $i++) {
    $running = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { try { $_.Path -and $_.Path.StartsWith($full, [StringComparison]::OrdinalIgnoreCase) } catch { $false } })
    if ($running.Count -eq 0) { return }
    $running | ForEach-Object { Write-Host "stopping $($_.ProcessName) ($($_.Id))"; Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Seconds 2
  }
}

function Get-PeHashes {
  # relative path (lower case) -> SHA-256 of every PE file under Root, found by header.
  param([Parameter(Mandatory)][string]$Root)
  . (Join-Path $script:WinDir 'component_policy.ps1')
  $Root = (Resolve-Path -LiteralPath $Root).Path
  $map = @{}
  foreach ($entry in Get-TreeFiles -Root $Root) {
    if (Test-PeHeader -Path $entry.File.FullName) { $map[$entry.Rel] = (Get-FileHash -LiteralPath $entry.File.FullName -Algorithm SHA256).Hash }
  }
  return $map
}

function Assert-InstalledTree {
  # Verifies an installed tree against components.json and proves the installer changed no PE file
  # of the signed tree it was built from.
  param(
    [Parameter(Mandatory)][string]$Dir,
    [Parameter(Mandatory)][string]$SignedTree,
    [Parameter(Mandatory)][string]$ExpectedSha256,
    [Parameter(Mandatory)][string]$TrustCertificate,
    [Parameter(Mandatory)][string]$EngineSha256,
    [switch]$Portable
  )
  Write-Host "--- installed tree $Dir (portable=$([bool]$Portable))"
  & (Join-Path $script:WinDir 'verify_signatures.ps1') -Root $Dir -ExpectedSha256 $ExpectedSha256 -EngineSha256 $EngineSha256 -TrustCertificate $TrustCertificate
  if ($LASTEXITCODE -ne 0) { throw "the installed tree $Dir does not satisfy components.json" }
  $signed = Get-PeHashes -Root $SignedTree
  $installed = Get-PeHashes -Root $Dir
  foreach ($k in $signed.Keys) {
    if (-not $installed.ContainsKey($k)) { throw "$k was in the signed tree but was not installed" }
    if ($installed[$k] -ne $signed[$k]) { throw "$k differs between the signed tree and the installed tree" }
  }
  foreach ($k in $installed.Keys) {
    if (-not $signed.ContainsKey($k) -and $k -ne 'unins000.exe') { throw "$k was installed but is not in the signed tree" }
  }
  Write-Host "all $($signed.Count) PE files of the signed tree were installed unchanged"
  $uninstaller = Join-Path $Dir 'unins000.exe'
  if ($Portable) {
    if (Test-Path -LiteralPath $uninstaller) { throw 'a portable install must not write an uninstaller' }
    if (-not (Test-Path -LiteralPath (Join-Path $Dir 'portable.marker'))) { throw 'portable.marker is missing from the portable install' }
  } else {
    if (-not (Test-Path -LiteralPath $uninstaller)) { throw 'unins000.exe was not written' }
    & (Join-Path $script:WinDir 'verify_signatures.ps1') -Path $uninstaller -ExpectedSha256 $ExpectedSha256 -TrustCertificate $TrustCertificate
    if ($LASTEXITCODE -ne 0) { throw 'the uninstaller is not signed by the Otzaria test identity' }
    if (Test-Path -LiteralPath (Join-Path $Dir 'portable.marker')) { throw 'a regular install must not carry portable.marker' }
  }
}

function Assert-Uninstalled {
  param([Parameter(Mandatory)][string]$Dir, [int]$TimeoutSec = 180)
  $uninstaller = Join-Path $Dir 'unins000.exe'
  Stop-AppUnder -Dir $Dir
  Invoke-Setup -Exe $uninstaller -Arguments @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART') -TimeoutSec $TimeoutSec
  # the uninstaller copies itself to a temporary file and exits: the real work finishes afterwards
  $deadline = (Get-Date).AddSeconds($TimeoutSec)
  while ((Test-Path -LiteralPath $Dir) -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 2 }
  if (Test-Path -LiteralPath $Dir) {
    Get-ChildItem -LiteralPath $Dir -Recurse -Force | Select-Object -First 30 FullName | Format-Table -HideTableHeaders | Out-Host
    throw "the folder $Dir still exists after the uninstaller ran"
  }
  Write-Host "the signed uninstaller removed $Dir"
}
