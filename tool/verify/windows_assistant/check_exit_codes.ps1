<#
.SYNOPSIS
  Checks that the exit-code table of the Windows download assistant matches the verifier.

  installer/download_assistant_verify.iss maps every exit code of tool/verify/otzaria_verify.dart
  to a CustomMessages key (function VerifierMessageKey). This script compares that table with
    1. the codes the verifier documents in its header comment ("Exit codes: ..."),
    2. exitCodeFor() (one line per ReleaseVerificationFailure) and the exitUsage / exitUnreadable constants,
    3. the Hebrew and English [CustomMessages] of download_assistant.iss.
  It needs no Inno Setup and no Dart. Exit code 0 = the table is complete and consistent.

    pwsh tool/verify/windows_assistant/check_exit_codes.ps1
#>
[CmdletBinding()]
param(
  [string]$Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
)
$ErrorActionPreference = 'Stop'
$failures = [System.Collections.Generic.List[string]]::new()
function Fail([string]$message) { $failures.Add($message); Write-Host "FAIL: $message" }

$verifier = Get-Content -LiteralPath (Join-Path $Root 'tool/verify/otzaria_verify.dart') -Raw -Encoding UTF8
$verify = Get-Content -LiteralPath (Join-Path $Root 'installer/download_assistant_verify.iss') -Raw -Encoding UTF8
$script = Get-Content -LiteralPath (Join-Path $Root 'installer/download_assistant.iss') -Raw -Encoding UTF8

# 1. the codes in the verifier's own documentation
$header = [regex]::Match($verifier, '(?s)Exit codes:(.*?)\r?\n\s*library;')
if (-not $header.Success) { throw 'cannot find the "Exit codes:" paragraph in otzaria_verify.dart' }
$documented = @{}
foreach ($m in [regex]::Matches(($header.Groups[1].Value -replace '(?m)^\s*///', ' '), '(\d+)\s+([A-Za-z][^;.:]*?)(?=[;.]|\s*\()')) {
  $documented[[int]$m.Groups[1].Value] = $m.Groups[2].Value.Trim()
}
if ($documented.Count -lt 8) { throw "parsed only $($documented.Count) documented exit codes: $($documented.Keys -join ',')" }

# 2. the codes the verifier actually returns
$actual = @{}
foreach ($m in [regex]::Matches($verifier, 'ReleaseVerificationFailure\.(\w+)\s*=>\s*(\d+)')) {
  $actual[$m.Groups[1].Value] = [int]$m.Groups[2].Value
}
$usage = [int][regex]::Match($verifier, 'const int exitUsage\s*=\s*(\d+)').Groups[1].Value
$unreadable = [int][regex]::Match($verifier, 'const int exitUnreadable\s*=\s*(\d+)').Groups[1].Value
if ($actual.Count -ne 8 -or $usage -ne 2 -or $unreadable -ne 3) {
  throw "unexpected verifier source: $($actual.Count) failures, usage=$usage unreadable=$unreadable"
}

# 3. the assistant's table
$body = [regex]::Match($verify, '(?s)function VerifierMessageKey\(Code: Integer\): String;.*?\r?\nend;').Value
if (-not $body) { throw 'VerifierMessageKey is missing from download_assistant_verify.iss' }
$table = @{}
foreach ($m in [regex]::Matches($body, "(?m)^\s*(\d+):\s*Result := '(\w+)';")) { $table[[int]$m.Groups[1].Value] = $m.Groups[2].Value }
$fallback = [regex]::Match($body, "(?s)\belse\s+Result := '(\w+)';").Groups[1].Value
if ($fallback -ne 'VerifyFailed') { Fail "the fallback key of VerifierMessageKey is '$fallback', expected VerifyFailed" }

# what each ReleaseVerificationFailure must be shown as
$expectedKey = @{
  unsigned = 'VerifyUnsigned'; badSignature = 'VerifyBadSignature'; untrustedKey = 'VerifyUntrusted'
  mismatch = 'VerifyMismatch'; wrongRelease = 'VerifyWrongRelease'; malformed = 'VerifyMalformed'
  rollback = 'VerifyRollback'; network = 'VerifyUnreadable'
}
foreach ($name in $actual.Keys) {
  $code = $actual[$name]
  if (-not $expectedKey.ContainsKey($name)) { Fail "ReleaseVerificationFailure.$name has no expected message key in this check"; continue }
  if (-not $table.ContainsKey($code)) { Fail "exit code $code ($name) is missing from VerifierMessageKey"; continue }
  if ($table[$code] -ne $expectedKey[$name]) { Fail "exit code $code ($name) maps to $($table[$code]), expected $($expectedKey[$name])" }
}
if ($table[$usage] -ne 'VerifyFailed') { Fail "usage exit code $usage must map to VerifyFailed" }
if ($table[$unreadable] -ne 'VerifyUnreadable') { Fail "unreadable exit code $unreadable must map to VerifyUnreadable" }
$known = @($actual.Values) + @($usage, $unreadable) | Sort-Object -Unique
foreach ($code in $table.Keys) {
  if ($known -notcontains $code) { Fail "VerifierMessageKey maps $code, which the verifier never returns" }
}

# the documentation of the verifier lists exactly the codes it returns (plus 0 for success)
foreach ($code in $known) {
  if (-not $documented.ContainsKey($code)) { Fail "exit code $code is not documented in the verifier header" }
}
foreach ($code in $documented.Keys) {
  if ($code -ne 0 -and $known -notcontains $code) { Fail "the verifier header documents $code, which it never returns" }
}

# every key exists in both languages
$keys = @($table.Values) + @('CheckingSignatures') | Sort-Object -Unique
foreach ($key in $keys) {
  foreach ($lang in 'english', 'hebrew') {
    if ($script -notmatch "(?m)^$lang\.$key=\S") { Fail "[CustomMessages] has no $lang.$key" }
  }
}

if ($failures.Count -gt 0) {
  Write-Host "exit-code table: $($failures.Count) problem(s)"
  exit 1
}
Write-Host ("exit-code table OK: " + (($known | ForEach-Object { "$_=$($table[$_])" }) -join ', '))
exit 0
