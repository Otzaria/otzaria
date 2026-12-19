<#
.SYNOPSIS
  Embeds a VERSIONINFO resource into an UNSIGNED Windows executable that has none
  (Dart AOT executables such as otzaria_updater.exe / otzaria_verify.exe).

.DESCRIPTION
  Values come from tool/identity/product_identity.json; -Version is the pubspec version
  (major.minor.patch+code) and the numbers follow tool/windows/OtzariaVersion.ps1. Run it before signing, hashing,
  manifests and attestation: a signed file is refused, because editing it would invalidate
  the signature. Third-party files must never be passed to this script.
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][string]$File,
  [Parameter(Mandatory = $true)][string]$Version,
  [string]$IdentityPath = (Join-Path $PSScriptRoot '..\identity\product_identity.json')
)

$ErrorActionPreference = 'Stop'
$target = (Resolve-Path -LiteralPath $File).Path
$name = [IO.Path]::GetFileName($target)
$identity = Get-Content -LiteralPath $IdentityPath -Raw -Encoding UTF8 | ConvertFrom-Json
$component = $identity.components.PSObject.Properties | Where-Object { $_.Name -ieq $name } | Select-Object -First 1
if (-not $component) { throw "$name is not an Otzaria component listed in product_identity.json" }
# Numeric fields: major.minor.patch.hotfix; text fields: the full version with the build number.
. (Join-Path $PSScriptRoot 'OtzariaVersion.ps1')
$resolved = ConvertTo-OtzariaWindowsVersion -Version $Version
$numbers = @($resolved.Major, $resolved.Minor, $resolved.Patch, $resolved.Hotfix)
$textVersion = $resolved.Text

$signature = Get-AuthenticodeSignature -LiteralPath $target
if ($signature.Status -ne 'NotSigned') { throw "$name is already signed ($($signature.Status)); embed properties before signing" }

function ConvertTo-Utf16([string]$text) { , [Text.Encoding]::Unicode.GetBytes($text) }
function Add-Padding([System.Collections.Generic.List[byte]]$bytes) { while ($bytes.Count % 4 -ne 0) { $bytes.Add(0) } }

function New-Node([string]$key, [byte[]]$value, [int]$valueLength, [int]$type, [byte[][]]$children) {
  $node = New-Object System.Collections.Generic.List[byte]
  $node.AddRange([byte[]](0, 0))
  $node.AddRange([BitConverter]::GetBytes([uint16]$valueLength))
  $node.AddRange([BitConverter]::GetBytes([uint16]$type))
  $node.AddRange((ConvertTo-Utf16 $key)); $node.AddRange([byte[]](0, 0))
  Add-Padding $node
  if ($value) { $node.AddRange($value) }
  foreach ($child in $children) { Add-Padding $node; $node.AddRange($child) }
  $length = [BitConverter]::GetBytes([uint16]$node.Count)
  $node[0] = $length[0]; $node[1] = $length[1]
  , $node.ToArray()
}

function New-StringNode([string]$key, [string]$value) {
  [byte[]]$bytes = (ConvertTo-Utf16 $value) + [byte[]](0, 0)
  New-Node $key $bytes ($bytes.Length / 2) 1 @()
}

$fixed = New-Object System.Collections.Generic.List[byte]
[uint32]$ms = ([uint32]$numbers[0] -shl 16) -bor [uint32]$numbers[1]
[uint32]$ls = ([uint32]$numbers[2] -shl 16) -bor [uint32]$numbers[3]
foreach ($v in @([Convert]::ToUInt32("FEEF04BD", 16), [uint32]0x00010000, $ms, $ls, $ms, $ls, [uint32]0x3F, [uint32]0, [uint32]0x00040004, [uint32]1, [uint32]0, [uint32]0, [uint32]0)) {
  $fixed.AddRange([BitConverter]::GetBytes([uint32]$v))
}

$strings = [ordered]@{
  CompanyName      = $identity.company
  FileDescription  = $component.Value.description
  FileVersion      = $textVersion
  InternalName     = $component.Value.internalName
  LegalCopyright   = $identity.legalCopyright
  OriginalFilename = $name
  ProductName      = $identity.productName
  ProductVersion   = $textVersion
}
$stringNodes = foreach ($entry in $strings.GetEnumerator()) { , (New-StringNode $entry.Key $entry.Value) }
$table = New-Node '040904B0' $null 0 1 $stringNodes
$stringFileInfo = New-Node 'StringFileInfo' $null 0 1 @(, $table)
$translation = New-Node 'Translation' ([byte[]](0x09, 0x04, 0xB0, 0x04)) 4 0 @()
$varFileInfo = New-Node 'VarFileInfo' $null 0 1 @(, $translation)
$root = New-Node 'VS_VERSION_INFO' $fixed.ToArray() 52 0 @($stringFileInfo, $varFileInfo)

Add-Type -Namespace Otzaria -Name Win32Res -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError = true, CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
public static extern System.IntPtr BeginUpdateResource(string fileName, bool deleteExisting);
[System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError = true)]
public static extern bool UpdateResource(System.IntPtr update, System.IntPtr type, System.IntPtr name, ushort language, byte[] data, uint size);
[System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError = true)]
public static extern bool EndUpdateResource(System.IntPtr update, bool discard);
'@

$handle = [Otzaria.Win32Res]::BeginUpdateResource($target, $false)
if ($handle -eq [IntPtr]::Zero) { throw "BeginUpdateResource failed: $([Runtime.InteropServices.Marshal]::GetLastWin32Error())" }
$ok = [Otzaria.Win32Res]::UpdateResource($handle, [IntPtr]16, [IntPtr]1, 0x0409, $root, [uint32]$root.Length)
if (-not $ok) { [void][Otzaria.Win32Res]::EndUpdateResource($handle, $true); throw "UpdateResource failed: $([Runtime.InteropServices.Marshal]::GetLastWin32Error())" }
if (-not [Otzaria.Win32Res]::EndUpdateResource($handle, $false)) { throw "EndUpdateResource failed: $([Runtime.InteropServices.Marshal]::GetLastWin32Error())" }
Write-Host "Embedded VERSIONINFO $($resolved.Numeric) ($textVersion) into $name"
