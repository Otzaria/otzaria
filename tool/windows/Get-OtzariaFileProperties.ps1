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
  -RequiredFiles (names or wildcards) fails -Strict when an Otzaria file is absent from the scan.
  -ExpectedVersion (pubspec version, e.g. 0.9.98+99803) makes the version a checked property:
  components carry it in FileVersion/ProductVersion and in the numeric FILEVERSION; setup
  installers and unins000.exe carry the numeric version in FileVersion and the text in
  ProductVersion (rule: tool/windows/OtzariaVersion.ps1). -ExpectedAssistantVersion (a release
  tag, e.g. 0.9.98.3+809) does the same for the Download Assistant.
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true, Position = 0)][string[]]$Path,
  [string]$IdentityPath = (Join-Path $PSScriptRoot '..\identity\product_identity.json'),
  [string]$ReportPath,
  [ValidateSet('csv', 'json', 'md')][string]$Format = 'md',
  [switch]$Strict,
  [switch]$RequireSigned,
  [string]$ExpectedVersion,
  [string]$ExpectedAssistantVersion,
  [string[]]$RequiredFiles = @()
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'OtzariaVersion.ps1')
$expected = if ($ExpectedVersion) { ConvertTo-OtzariaWindowsVersion -Version $ExpectedVersion }
$expectedAssistant = if ($ExpectedAssistantVersion) { ConvertTo-OtzariaWindowsVersion -Version $ExpectedAssistantVersion -ReleaseTag }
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
  $vi = $file.VersionInfo
  # Inno Setup stores its string values padded with trailing blanks; the Properties dialog shows them trimmed.
  $info = [pscustomobject]@{
    CompanyName = "$($vi.CompanyName)".Trim(); ProductName = "$($vi.ProductName)".Trim()
    FileDescription = "$($vi.FileDescription)".Trim(); LegalCopyright = "$($vi.LegalCopyright)".Trim()
    FileVersion = "$($vi.FileVersion)".Trim(); ProductVersion = "$($vi.ProductVersion)".Trim()
    OriginalFilename = "$($vi.OriginalFilename)".Trim(); InternalName = "$($vi.InternalName)".Trim()
    FileMajorPart = $vi.FileMajorPart; FileMinorPart = $vi.FileMinorPart
    FileBuildPart = $vi.FileBuildPart; FilePrivatePart = $vi.FilePrivatePart
  }
  $signature = Get-AuthenticodeSignature -LiteralPath $file.FullName
  $kind = Get-OwnerKind $file.Name
  $problems = New-Object System.Collections.Generic.List[string]
  # Inno builds unins000.exe from its own runtime: the numeric FILEVERSION and OriginalFilename are Inno's; the text fields are ours.
  $isUninstaller = $file.Name -match '^unins\d{3}\.exe$'
  if ($kind -ne 'third-party') {
    if ($info.CompanyName -ne $identity.company) { $problems.Add("CompanyName='$($info.CompanyName)'") }
    if ($kind -eq 'component' -and $info.ProductName -ne $identity.productName) { $problems.Add("ProductName='$($info.ProductName)'") }
    if ([string]::IsNullOrWhiteSpace($info.ProductName)) { $problems.Add('ProductName empty') }
    if ([string]::IsNullOrWhiteSpace($info.FileDescription)) { $problems.Add('FileDescription empty') }
    if ($info.LegalCopyright -ne $identity.legalCopyright) { $problems.Add("LegalCopyright='$($info.LegalCopyright)'") }
    if ($info.LegalCopyright -match 'com\.example|sivan22') { $problems.Add('stale copyright') }
    if ($info.CompanyName -match 'sivan22' -or $info.FileDescription -match 'com\.example') { $problems.Add('stale value') }
    if ([string]::IsNullOrWhiteSpace($info.FileVersion) -or $info.FileVersion -match '^0([.,]\s*0)*$') { $problems.Add("FileVersion='$($info.FileVersion)'") }
    if ([string]::IsNullOrWhiteSpace($info.ProductVersion) -or $info.ProductVersion -match '^0([.,]\s*0)*$') { $problems.Add("ProductVersion='$($info.ProductVersion)'") }
    if ($kind -eq 'component') {
      if ($info.OriginalFilename -ne $file.Name) { $problems.Add("OriginalFilename='$($info.OriginalFilename)'") }
    } elseif (-not $isUninstaller -and [string]::IsNullOrWhiteSpace($info.OriginalFilename)) { $problems.Add('OriginalFilename empty') }
    $isAssistant = $file.Name -match 'download-assistant'
    if ($kind -eq 'installer' -and -not $isAssistant -and $info.ProductName -ne $identity.productName) { $problems.Add("ProductName='$($info.ProductName)'") }
    $want = if ($isAssistant) { $expectedAssistant } else { $expected }
    if ($want) {
      $raw = "$($info.FileMajorPart).$($info.FileMinorPart).$($info.FileBuildPart).$($info.FilePrivatePart)"
      if (-not $isUninstaller -and $raw -ne $want.Numeric) { $problems.Add("FILEVERSION=$raw, expected $($want.Numeric)") }
      $expectedFileVersion = if ($kind -eq 'component') { $want.Text } else { $want.Numeric }
      if (-not $isUninstaller -and $info.FileVersion -ne $expectedFileVersion) { $problems.Add("FileVersion='$($info.FileVersion)', expected '$expectedFileVersion'") }
      if ($info.ProductVersion -ne $want.Text) { $problems.Add("ProductVersion='$($info.ProductVersion)', expected '$($want.Text)'") }
    }
    if ($RequireSigned -and $signature.Status -ne 'Valid') { $problems.Add("Signature=$($signature.Status)") }
  }
  [pscustomobject][ordered]@{
    File             = $file.Name
    Kind             = $kind
    ProductName      = $info.ProductName
    CompanyName      = $info.CompanyName
    FileDescription  = $info.FileDescription
    FileVersion      = $info.FileVersion
    FileVersionRaw   = "$($info.FileMajorPart).$($info.FileMinorPart).$($info.FileBuildPart).$($info.FilePrivatePart)"
    ProductVersion   = $info.ProductVersion
    OriginalFilename = $info.OriginalFilename
    InternalName     = $info.InternalName
    LegalCopyright   = $info.LegalCopyright
    Signer           = if ($signature.SignerCertificate) { $signature.SignerCertificate.Subject } else { '' }
    SignatureStatus  = [string]$signature.Status
    Problems         = ($problems -join '; ')
  }
}

$rows | Format-Table File, Kind, CompanyName, ProductName, FileVersion, FileVersionRaw, SignatureStatus, Problems -AutoSize -Wrap | Out-String -Width 300 | Write-Host

if ($ReportPath) {
  switch ($Format) {
    'csv' { $rows | Export-Csv -LiteralPath $ReportPath -NoTypeInformation -Encoding UTF8 }
    'json' { $rows | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $ReportPath -Encoding UTF8 }
    'md' {
      $lines = @('| File | Kind | Product | Company | Description | FileVersion | FileVersionRaw | ProductVersion | OriginalFilename | Copyright | Signer | Signature | Problems |', '|---|---|---|---|---|---|---|---|---|---|---|---|---|')
      foreach ($r in $rows) {
        $cells = @($r.File, $r.Kind, $r.ProductName, $r.CompanyName, $r.FileDescription, $r.FileVersion, $r.FileVersionRaw, $r.ProductVersion, $r.OriginalFilename, $r.LegalCopyright, $r.Signer, $r.SignatureStatus, $r.Problems) | ForEach-Object { ([string]$_) -replace '\|', '/' }
        $lines += '| ' + ($cells -join ' | ') + ' |'
      }
      $lines | Set-Content -LiteralPath $ReportPath -Encoding UTF8
    }
  }
}

$missing = @($RequiredFiles | Where-Object { $pattern = $_; -not ($rows | Where-Object { $_.File -like $pattern -and $_.Kind -ne 'third-party' }) })
if ($missing.Count -gt 0) {
  Write-Host "Required Otzaria files missing from the scan: $($missing -join ', ')"
  if ($Strict) { exit 1 }
}

$bad = @($rows | Where-Object { $_.Problems })
if ($bad.Count -gt 0) {
  Write-Host "Otzaria-owned files with problems: $($bad.Count)"
  if ($Strict) { exit 1 }
}

# Explicit success code: the callers test $LASTEXITCODE, which is $null when nothing native ran.
exit 0
