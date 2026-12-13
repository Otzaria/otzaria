<#
.SYNOPSIS
  Shared helpers for the Windows component policy (components.json). Dot-source it:
      . (Join-Path $PSScriptRoot 'component_policy.ps1')

.DESCRIPTION
  components.json decides, per file of the distribution tree, WHICH signature it must
  carry. There are four classes:
    otzaria   Otzaria-owned: must carry the Otzaria Authenticode signature (and nothing else).
    vendor    third-party and vendor-signed: valid signature by an allow-listed subject.
    pinned    third-party, unsigned: byte-identical to a pinned SHA-256.
    engine    the patched flutter_windows.dll: byte-identical to the SHA-256 the build pinned.
  A PE file is recognised by its header (MZ + PE signature), never by its extension alone,
  and a file that has an executable extension but is not a PE is an error, not a skip.
#>

function Test-PeHeader {
  # True when the file starts with MZ and carries the "PE\0\0" signature at e_lfanew.
  param([Parameter(Mandatory)][string]$Path)
  $stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
  try {
    if ($stream.Length -lt 64) { return $false }
    $head = New-Object byte[] 64
    if ($stream.Read($head, 0, 64) -ne 64) { return $false }
    if ($head[0] -ne 0x4D -or $head[1] -ne 0x5A) { return $false }
    $offset = [BitConverter]::ToInt32($head, 60)
    if ($offset -lt 64 -or $offset -gt ($stream.Length - 4)) { return $false }
    $stream.Position = $offset
    $sig = New-Object byte[] 4
    if ($stream.Read($sig, 0, 4) -ne 4) { return $false }
    return ($sig[0] -eq 0x50 -and $sig[1] -eq 0x45 -and $sig[2] -eq 0 -and $sig[3] -eq 0)
  } finally { $stream.Dispose() }
}

function Get-TreeFiles {
  # Every file under Root with its policy path (relative, forward slashes, lower case). The relative
  # path is built from the names while walking, never by cutting a prefix off a full path: on a
  # runner the same folder can be spelled both with a short (RUNNER~1) and a long user name.
  param([Parameter(Mandatory)][string]$Root)
  $stack = New-Object System.Collections.Generic.Stack[object]
  $stack.Push([pscustomobject]@{ Dir = $Root; Rel = '' })
  while ($stack.Count -gt 0) {
    $item = $stack.Pop()
    foreach ($child in Get-ChildItem -LiteralPath $item.Dir -Force) {
      $rel = if ($item.Rel) { $item.Rel + '/' + $child.Name } else { $child.Name }
      if ($child.PSIsContainer) {
        if (-not ($child.Attributes -band [IO.FileAttributes]::ReparsePoint)) { $stack.Push([pscustomobject]@{ Dir = $child.FullName; Rel = $rel }) }
      } else {
        [pscustomobject]@{ File = $child; Rel = $rel.ToLowerInvariant() }
      }
    }
  }
}

function Read-ComponentPolicy {
  param([Parameter(Mandatory)][string]$Path)
  $policy = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
  if ($policy.schemaVersion -ne 1) { throw "components.json: unsupported schemaVersion '$($policy.schemaVersion)'." }
  $index = @{}
  function Add-Entry([string]$class, $entry) {
    $key = ([string]$entry.path).ToLowerInvariant()
    if ([string]::IsNullOrWhiteSpace($key) -or $key -ne ($key -replace '\\', '/') -or $key.StartsWith('/')) {
      throw "components.json: bad path '$($entry.path)' (relative, forward slashes)."
    }
    if ($index.ContainsKey($key)) { throw "components.json: '$key' is listed twice ($($index[$key].Class) and $class)." }
    $index[$key] = [pscustomobject]@{ Class = $class; Entry = $entry; Path = $key }
  }
  foreach ($e in @($policy.otzariaOwned)) { Add-Entry 'otzaria' $e }
  foreach ($e in @($policy.thirdParty.vendorSigned)) {
    Add-Entry 'vendor' $e
    if (-not $e.allowedSubjects -or @($e.allowedSubjects).Count -eq 0) { throw "components.json: vendor file '$($e.path)' has no allowedSubjects." }
    foreach ($id in @($e.allowedSubjects)) {
      if (-not $policy.thirdParty.subjects.PSObject.Properties[$id]) { throw "components.json: vendor file '$($e.path)' names an unknown subject '$id'." }
    }
  }
  foreach ($e in @($policy.thirdParty.pinnedUnsigned)) {
    Add-Entry 'pinned' $e
    if (([string]$e.sha256) -notmatch '^[0-9a-fA-F]{64}$') { throw "components.json: pinned file '$($e.path)' has no valid sha256." }
  }
  Add-Entry 'engine' $policy.engine
  $extensions = @($policy.peExtensions | ForEach-Object { $_.ToLowerInvariant() })
  if ($extensions.Count -eq 0) { throw 'components.json: peExtensions is empty.' }
  return [pscustomobject]@{ Raw = $policy; Index = $index; Extensions = $extensions }
}

function Get-TreeCandidates {
  # Files of the tree that must be classified: PE by header, or an executable extension.
  # A file with an executable extension that is not a PE comes back with IsPe = $false (an error
  # for the caller, never a skip).
  param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)]$Policy)
  $Root = (Resolve-Path -LiteralPath $Root).Path
  foreach ($entry in Get-TreeFiles -Root $Root) {
    $f = $entry.File
    $hasExt = $Policy.Extensions -contains $f.Extension.ToLowerInvariant()
    $pe = $false
    try { $pe = Test-PeHeader -Path $f.FullName } catch { $pe = $false; Write-Verbose "cannot read $($f.FullName): $_" }
    if (-not $pe -and -not $hasExt) { continue }
    [pscustomobject]@{ File = $f; Rel = $entry.Rel; IsPe = $pe }
  }
}

function Get-SignerSha256 {
  param([Security.Cryptography.X509Certificates.X509Certificate2]$Certificate)
  $sha = [Security.Cryptography.SHA256]::Create()
  try { return [BitConverter]::ToString($sha.ComputeHash($Certificate.RawData)).Replace('-', '') } finally { $sha.Dispose() }
}

function Test-SubjectAllowed {
  # allowedSubjects: [{ commonName, organization }]; both must match the signer's subject.
  param([string]$Subject, $Allowed)
  foreach ($a in @($Allowed)) {
    $cn = [regex]::Match($Subject, '(?:^|, )CN=([^,]+)').Groups[1].Value.Trim()
    $o = [regex]::Match($Subject, '(?:^|, )O=([^,]+)').Groups[1].Value.Trim()
    if ($cn -ceq $a.commonName -and $o -ceq $a.organization) { return $true }
  }
  return $false
}

function Get-EntrySubjects {
  param([Parameter(Mandatory)]$Policy, [Parameter(Mandatory)]$Entry)
  @($Entry.allowedSubjects | ForEach-Object { $Policy.Raw.thirdParty.subjects.PSObject.Properties[$_].Value })
}
