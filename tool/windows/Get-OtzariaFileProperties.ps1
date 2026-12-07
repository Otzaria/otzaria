<#
.SYNOPSIS
  Reports the file properties and Authenticode status of Windows artifacts.

.DESCRIPTION
  Reads FileVersionInfo and Get-AuthenticodeSignature of every .exe/.dll/.msi/.sys under -Path
  and writes a table (console, optional CSV/JSON/Markdown). Files that belong to Otzaria
  (see tool/identity/product_identity.json and the installer names) are checked against the
  central identity; third-party files are listed but never judged.

  -Strict exits 1 when an Otzaria-owned file has a wrong or missing property.
  -RequireSigned additionally requires Status=Valid for Otzaria-owned files.
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true, Position = 0)][string[]]$Path,
  [string]$IdentityPath = (Join-Path $PSScriptRoot '..\identity\product_identity.json'),
  [string]$ReportPath,
  [ValidateSet('csv', 'json', 'md')][string]$Format = 'md',
  [switch]$Strict,
  [switch]$RequireSigned
)

$ErrorActionPreference = 'Stop'
$identity = Get-Content -LiteralPath $IdentityPath -Raw -Encoding UTF8 | ConvertFrom-Json
$components = @{}
foreach ($p in $identity.components.PSObject.Properties) { $components[$p.Name.ToLowerInvariant()] = $p.Value }

$ownedInstaller = @(
  '^otzaria-[0-9][0-9.]*-windows(_arm64)?(-full)?\.exe$',
  '^otzaria-download-assistant-windows\.exe$',
  '^unins\d{3}\.exe$'
)
$extensions = @('.exe', '.dll', '.msi', '.sys')

function Get-OwnerKind([string]$name) {
  $lower = $name.ToLowerInvariant()
  if ($components.ContainsKey($lower)) { return 'component' }
  foreach ($pattern in $ownedInstaller) { if ($lower -match $pattern) { return 'installer' } }
  return 'third-party'
}

$files = foreach ($root in $Path) {
  $item = Get-Item -LiteralPath $root
  if ($item.PSIsContainer) {
    Get-ChildItem -LiteralPath $item.FullName -Recurse -File | Where-Object { $extensions -contains $_.Extension.ToLowerInvariant() }
  } else { $item }
}

$rows = foreach ($file in $files | Sort-Object FullName) {
  $info = $file.VersionInfo
  $signature = Get-AuthenticodeSignature -LiteralPath $file.FullName
  $kind = Get-OwnerKind $file.Name
  $problems = New-Object System.Collections.Generic.List[string]
  if ($kind -ne 'third-party') {
    if ($info.CompanyName -ne $identity.company) { $problems.Add("CompanyName='$($info.CompanyName)'") }
    if ($kind -eq 'component' -and $info.ProductName -ne $identity.productName) { $problems.Add("ProductName='$($info.ProductName)'") }
    if ([string]::IsNullOrWhiteSpace($info.ProductName)) { $problems.Add('ProductName empty') }
    if ([string]::IsNullOrWhiteSpace($info.FileDescription)) { $problems.Add('FileDescription empty') }
    if ($info.LegalCopyright -notmatch '^Copyright \(c\) \d{4} Otzaria Project') { $problems.Add("LegalCopyright='$($info.LegalCopyright)'") }
    if ($info.LegalCopyright -match 'com\.example|sivan22') { $problems.Add('stale copyright') }
    if ($info.CompanyName -match 'sivan22' -or $info.FileDescription -match 'com\.example') { $problems.Add('stale value') }
    if ([string]::IsNullOrWhiteSpace($info.FileVersion) -or $info.FileVersion -match '^0([.,]\s*0)*$') { $problems.Add("FileVersion='$($info.FileVersion)'") }
    if ([string]::IsNullOrWhiteSpace($info.ProductVersion) -or $info.ProductVersion -match '^0([.,]\s*0)*$') { $problems.Add("ProductVersion='$($info.ProductVersion)'") }
    if ($kind -eq 'component') {
      if ($info.OriginalFilename -ne $file.Name) { $problems.Add("OriginalFilename='$($info.OriginalFilename)'") }
    } elseif ([string]::IsNullOrWhiteSpace($info.OriginalFilename)) { $problems.Add('OriginalFilename empty') }
    if ($RequireSigned -and $signature.Status -ne 'Valid') { $problems.Add("Signature=$($signature.Status)") }
  }
  [pscustomobject][ordered]@{
    File             = $file.Name
    Kind             = $kind
    ProductName      = $info.ProductName
    CompanyName      = $info.CompanyName
    FileDescription  = $info.FileDescription
    FileVersion      = $info.FileVersion
    ProductVersion   = $info.ProductVersion
    OriginalFilename = $info.OriginalFilename
    InternalName     = $info.InternalName
    LegalCopyright   = $info.LegalCopyright
    Signer           = if ($signature.SignerCertificate) { $signature.SignerCertificate.Subject } else { '' }
    SignatureStatus  = [string]$signature.Status
    Problems         = ($problems -join '; ')
  }
}

$rows | Format-Table File, Kind, CompanyName, ProductName, FileVersion, SignatureStatus, Problems -AutoSize -Wrap | Out-String -Width 300 | Write-Host

if ($ReportPath) {
  switch ($Format) {
    'csv' { $rows | Export-Csv -LiteralPath $ReportPath -NoTypeInformation -Encoding UTF8 }
    'json' { $rows | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $ReportPath -Encoding UTF8 }
    'md' {
      $lines = @('| File | Kind | Product | Company | Description | FileVersion | ProductVersion | OriginalFilename | Copyright | Signer | Signature | Problems |', '|---|---|---|---|---|---|---|---|---|---|---|---|')
      foreach ($r in $rows) {
        $cells = @($r.File, $r.Kind, $r.ProductName, $r.CompanyName, $r.FileDescription, $r.FileVersion, $r.ProductVersion, $r.OriginalFilename, $r.LegalCopyright, $r.Signer, $r.SignatureStatus, $r.Problems) | ForEach-Object { ([string]$_) -replace '\|', '/' }
        $lines += '| ' + ($cells -join ' | ') + ' |'
      }
      $lines | Set-Content -LiteralPath $ReportPath -Encoding UTF8
    }
  }
}

$bad = @($rows | Where-Object { $_.Problems })
if ($bad.Count -gt 0) {
  Write-Host "Otzaria-owned files with problems: $($bad.Count)"
  if ($Strict) { exit 1 }
}
