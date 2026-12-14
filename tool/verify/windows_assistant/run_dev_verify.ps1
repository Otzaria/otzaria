<#
.SYNOPSIS
  Drives the REAL compiled Windows download assistant (built with /DDevVerifyDump) against signed
  test fixtures and checks every verification outcome and its side effects on disk.

  The assistant is compiled twice by the CI workflow:
    -StrictExe  PinnedFingerprints = the test key            (signature verification enforced)
    -EmptyExe   PinnedFingerprints empty                    (signature enforcement disabled)
  Both contain the dev seam DevVerifyDump (installer/download_assistant_verify.iss): no wizard, the
  release files come from a folder (/DevDir) instead of GitHub, the manifest from /DevManifest, the
  cache from /DevCache, the prepared output from /DevOut, the installer to run from /DevRun, and the
  outcome is written to /DevResult. The verifier inside the strict assistant is the real compiled
  tool/verify/otzaria_verify.exe.

  -Fixtures is the folder written by make_assistant_fixtures.py (signed with throw-away keys).

    pwsh tool/verify/windows_assistant/run_dev_verify.ps1 -StrictExe a.exe -EmptyExe b.exe -Fixtures fx
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$StrictExe,
  [Parameter(Mandatory)][string]$EmptyExe,
  [Parameter(Mandatory)][string]$Fixtures,
  [string]$LedgerExe,
  # No spaces in the path: the assistant parses its own command line.
  [string]$Work = (Join-Path ([IO.Path]::GetTempPath()) 'assistant-verify-work')
)
$ErrorActionPreference = 'Stop'
$Fixtures = (Resolve-Path -LiteralPath $Fixtures).Path
$StrictExe = (Resolve-Path -LiteralPath $StrictExe).Path
$EmptyExe = (Resolve-Path -LiteralPath $EmptyExe).Path
if ($LedgerExe) { $LedgerExe = (Resolve-Path -LiteralPath $LedgerExe).Path }
if (Test-Path -LiteralPath $Work) { Remove-Item -LiteralPath $Work -Recurse -Force }
New-Item -ItemType Directory -Path $Work | Out-Null
$GoodTag = '1.0.0+5'
$failures = [System.Collections.Generic.List[string]]::new()
$summary = [System.Collections.Generic.List[string]]::new()

# What the downloads leave in the cache (single files and split parts) ...
$cacheFiles = 'otzaria-windows.exe', 'otzaria-windows-full.part-001', 'otzaria-windows-full.part-002',
  'otzaria-library.part-001', 'otzaria-library.part-002', 'zmanenu.zip', 'semantic-model-old.bin'
# ... and what is placed in the output folder: the installer, the library parts (a Windows target keeps
# them as parts) and the joined whole installer (an .exe is assembled for a Windows target).
$outFiles = 'otzaria-windows.exe', 'otzaria-library.part-001', 'otzaria-library.part-002', 'otzaria-windows-full.exe', 'zmanenu.zip', 'semantic-model-old.bin'

function New-Scenario {
  param(
    [string]$Name,
    [string]$SumsSig = 'SHA256SUMS.asc',
    [string]$Key = 'otzaria-release-signing-key.asc',
    [string]$Assets = 'otzaria-release-assets.json',
    [string]$Manifest = 'otzaria-release-manifest.json',
    [string[]]$Missing = @(),
    [string]$Tag = $GoodTag
  )
  $dir = Join-Path $Work $Name
  $rel = Join-Path $dir 'release'; $cache = Join-Path $dir 'cache'; $out = Join-Path $dir 'out'; $dl = Join-Path $dir 'dl'
  New-Item -ItemType Directory -Path $rel, $cache, $out, $dl | Out-Null
  Copy-Item (Join-Path $Fixtures 'SHA256SUMS') (Join-Path $rel 'SHA256SUMS')
  Copy-Item (Join-Path $Fixtures $SumsSig) (Join-Path $rel 'SHA256SUMS.asc')
  Copy-Item (Join-Path $Fixtures $Key) (Join-Path $rel 'otzaria-release-signing-key.asc')
  Copy-Item (Join-Path $Fixtures $Assets) (Join-Path $rel 'otzaria-release-assets.json')
  Copy-Item (Join-Path $Fixtures "$Assets.asc") (Join-Path $rel 'otzaria-release-assets.json.asc')
  # the unverified download, under a name the signed list does not know
  Copy-Item (Join-Path $Fixtures $Manifest) (Join-Path $dl 'manifest.json')
  foreach ($m in $Missing) { Remove-Item (Join-Path $rel $m) }
  foreach ($f in $cacheFiles) {
    Copy-Item (Join-Path $Fixtures $f) (Join-Path $cache $f)
    # the marker the assistant writes after a download: user-writable, so it must not be trusted
    $hash = (Get-FileHash (Join-Path $Fixtures $f) -Algorithm SHA256).Hash.ToLowerInvariant()
    [IO.File]::WriteAllText((Join-Path $cache "$f.sha256"), "$hash  $f`n")
  }
  foreach ($f in $outFiles) { Copy-Item (Join-Path $Fixtures $f) (Join-Path $out $f) }
  [pscustomobject]@{ Name = $Name; Dir = $dir; Rel = $rel; Cache = $cache; Out = $out; Manifest = (Join-Path $dl 'manifest.json'); Tag = $Tag; Run = '' }
}

function Invoke-Assistant {
  param([string]$Exe, $S, [switch]$CacheProbe, [string]$CacheProfile,
    [string]$LedgerDir, [string]$LedgerTag, [string]$LedgerState)
  $result = Join-Path $S.Dir 'result.txt'
  if (Test-Path -LiteralPath $result) { Remove-Item -LiteralPath $result }
  $log = Join-Path $S.Dir 'setup.log'
  $argList = @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=$log",
    "/DevDir=$($S.Rel)", "/DevManifest=$($S.Manifest)", "/DevTag=$($S.Tag)",
    "/DevOut=$($S.Out)", "/DevResult=$result")
  if ($CacheProfile) { $argList += "/DevCacheProfile=$CacheProfile" }
  else { $argList += "/DevCache=$($S.Cache)" }
  if ($S.Run) { $argList += "/DevRun=$($S.Run)" }
  if ($CacheProbe) { $argList += '/DevCacheProbe=1' }
  if ($LedgerDir) {
    $argList += @("/DevLedgerDir=$LedgerDir", "/DevLedgerTag=$LedgerTag", "/DevLedgerState=$LedgerState")
  }
  $p = Start-Process -FilePath $Exe -ArgumentList $argList -PassThru
  if (-not $p.WaitForExit(180000)) { $p.Kill(); throw "$($S.Name): the assistant did not finish in 180 s" }
  $values = @{}
  if (Test-Path -LiteralPath $result) {
    foreach ($line in Get-Content -LiteralPath $result -Encoding UTF8) {
      $i = $line.IndexOf('=')
      if ($i -gt 0) { $values[$line.Substring(0, $i)] = $line.Substring($i + 1) }
    }
  }
  $values['_exit'] = "$($p.ExitCode)"
  $values['_log'] = $log
  $values
}

function Merge([hashtable]$Base, [hashtable]$Over) {
  $merged = $Base.Clone()
  foreach ($k in $Over.Keys) { $merged[$k] = $Over[$k] }
  $merged
}

function Assert-Outcome {
  param([string]$Title, $S, [string]$Exe, [hashtable]$Expect)
  $r = Invoke-Assistant -Exe $Exe -S $S
  $bad = @()
  if ($r['done'] -ne '1') { $bad += "no complete result file (assistant exit $($r['_exit']))" }
  foreach ($k in $Expect.Keys) {
    if ($r[$k] -ne $Expect[$k]) { $bad += "$k = '$($r[$k])', expected '$($Expect[$k])'" }
  }
  $line = '{0,-46} load={1} code={2} key={3} run={4} cache={5} output={6} runs={7} fetches={8}' -f $Title, $r['load'], $r['load.code'], $r['load.key'], $r['run'], $r['cache'], $r['output'], $r['verifier.runs'], $r['signature.fetches']
  $summary.Add($line)
  Write-Host $line
  if ($bad.Count -gt 0) {
    $failures.Add("${Title}: " + ($bad -join '; '))
    Write-Host "::error title=$Title::$($bad -join '; ')"
    if (Test-Path -LiteralPath $r['_log']) { Write-Host '--- setup log (tail) ---'; Get-Content -LiteralPath $r['_log'] -Tail 30 | Out-Host }
  }
  $r
}

function Assert-That {
  param([string]$Title, [bool]$Condition)
  if ($Condition) { Write-Host "ok   $Title" } else { $failures.Add($Title); Write-Host "::error::$Title" }
}

# Verification passes everywhere. Runs: 1 (manifest) + 1 (cache list) + 1 (placed-files list).
# Installer, full installer, library, external books, and the permanent semantic model.
$good = @{
  'strict' = '1'; 'load' = 'ok'; 'load.code' = '0'; 'load.key' = ''; 'components' = '5'
  'cache' = 'ok'; 'output' = 'ok'; 'verifier.runs' = '3'; 'signature.fetches' = '5'
}
function Refused([string]$key, [string]$code) {
  # the manifest is not accepted: nothing is parsed, so nothing is offered, downloaded or run
  @{ 'strict' = '1'; 'load' = 'fail'; 'load.key' = $key; 'load.code' = $code; 'components' = '0'
     'cache' = 'skipped'; 'output' = 'skipped'; 'run' = 'skipped'; 'verifier.runs' = '1'; 'signature.fetches' = '5' }
}

Write-Host '=== strict assistant (pinned key = the test key) ==='
$null = Assert-Outcome 'good release passes (incl. joined whole file)' (New-Scenario 'good') $StrictExe $good

$null = Assert-Outcome 'attacker signature on SHA256SUMS' (New-Scenario 'attacker-sig' -SumsSig 'SHA256SUMS.attacker.asc') $StrictExe (Refused 'VerifyBadSignature' '11')
$null = Assert-Outcome 'attacker key (not pinned)' (New-Scenario 'attacker-key' -SumsSig 'SHA256SUMS.attacker.asc' -Key 'attacker-key.asc') $StrictExe (Refused 'VerifyUntrusted' '12')
$null = Assert-Outcome 'tampered legacy manifest' (New-Scenario 'tampered-manifest' -Manifest 'otzaria-release-manifest.tampered.json') $StrictExe (Refused 'VerifyMismatch' '13')
$null = Assert-Outcome 'wrong tag pinned' (New-Scenario 'wrong-tag' -Tag '9.9.9') $StrictExe (Refused 'VerifyWrongRelease' '14')
$null = Assert-Outcome 'signed list of an old release' (New-Scenario 'old-release' -Assets 'otzaria-release-assets.old.json') $StrictExe (Refused 'VerifyWrongRelease' '14')
$null = Assert-Outcome 'signed list of another repository' (New-Scenario 'wrong-repo' -Assets 'otzaria-release-assets.wrongrepo.json') $StrictExe (Refused 'VerifyWrongRelease' '14')
$null = Assert-Outcome 'signed list of another project' (New-Scenario 'wrong-project' -Assets 'otzaria-release-assets.wrongproject.json') $StrictExe (Refused 'VerifyWrongRelease' '14')
$null = Assert-Outcome 'signed list disagrees with SHA256SUMS' (New-Scenario 'disagree' -Assets 'otzaria-release-assets.disagree.json') $StrictExe (Refused 'VerifyMismatch' '13')
$null = Assert-Outcome 'signed list names a file SHA256SUMS lacks' (New-Scenario 'notlisted' -Assets 'otzaria-release-assets.notlisted.json') $StrictExe (Refused 'VerifyMismatch' '13')

# a missing signature asset is a failure; the verifier is never asked and nothing is accepted
foreach ($missing in 'SHA256SUMS.asc', 'otzaria-release-assets.json.asc', 'otzaria-release-signing-key.asc', 'otzaria-release-assets.json', 'SHA256SUMS') {
  $null = Assert-Outcome "missing $missing" (New-Scenario "missing-$missing" -Missing @($missing)) $StrictExe @{
    'strict' = '1'; 'load' = 'fail'; 'load.key' = 'VerifyUnsigned'; 'load.code' = '-1'; 'components' = '0'
    'cache' = 'skipped'; 'output' = 'skipped'; 'verifier.runs' = '0' }
}

# garbage where the signature should be: a failure, whatever its precise code
$s = New-Scenario 'garbage-signature'
[IO.File]::WriteAllText((Join-Path $s.Rel 'SHA256SUMS.asc'), "not a signature`n")
$r = Assert-Outcome 'garbage instead of SHA256SUMS.asc' $s $StrictExe @{ 'load' = 'fail'; 'components' = '0'; 'cache' = 'skipped'; 'verifier.runs' = '1' }
Assert-That 'garbage signature gets a verifier failure code' (@('10', '11', '12', '15') -contains $r['load.code'])

# SHA256SUMS whose bytes were changed after signing
$s = New-Scenario 'tampered-sums'
[IO.File]::AppendAllText((Join-Path $s.Rel 'SHA256SUMS'), ('0' * 64) + "  evil.exe`n")
$null = Assert-Outcome 'SHA256SUMS changed after signing' $s $StrictExe (Refused 'VerifyBadSignature' '11')

# files: the manifest is fine, a downloaded file is not. Cache check: 1 batch + 5 single files, output: 1 batch.
$s = New-Scenario 'tampered-cache-part'
[IO.File]::WriteAllText((Join-Path $s.Cache 'otzaria-library.part-001'), 'XXXXXXXXXXXXXXXX')   # same size; the marker still says "good"
$null = Assert-Outcome 'cached part tampered (marker still matches)' $s $StrictExe (Merge $good @{ 'cache' = 'fail'; 'cache.key' = 'VerifyMismatch'; 'verifier.runs' = '8' })
Assert-That 'the tampered cached part was deleted' (-not (Test-Path (Join-Path $s.Cache 'otzaria-library.part-001')))
Assert-That 'its marker was deleted' (-not (Test-Path (Join-Path $s.Cache 'otzaria-library.part-001.sha256')))
Assert-That 'the other cached parts were kept' ((Test-Path (Join-Path $s.Cache 'otzaria-library.part-002')) -and (Test-Path (Join-Path $s.Cache 'otzaria-windows-full.part-001')))

$s = New-Scenario 'tampered-cache-exe'
[IO.File]::WriteAllText((Join-Path $s.Cache 'otzaria-windows.exe'), 'malware')
$null = Assert-Outcome 'cached installer tampered' $s $StrictExe (Merge $good @{ 'cache' = 'fail'; 'cache.key' = 'VerifyMismatch'; 'verifier.runs' = '8' })
Assert-That 'the tampered cached installer was deleted' (-not (Test-Path (Join-Path $s.Cache 'otzaria-windows.exe')))

$s = New-Scenario 'tampered-cache-full-part'
[IO.File]::WriteAllText((Join-Path $s.Cache 'otzaria-windows-full.part-002'), 'X' * 36)
$null = Assert-Outcome 'cached part of the joined installer tampered' $s $StrictExe (Merge $good @{ 'cache' = 'fail'; 'cache.key' = 'VerifyMismatch'; 'verifier.runs' = '8' })
Assert-That 'that part was deleted' (-not (Test-Path (Join-Path $s.Cache 'otzaria-windows-full.part-002')))

# placed files: 1 (manifest) + 1 (cache) + 1 (placed batch) + 3 single files (installer and two library parts)
$s = New-Scenario 'tampered-output-part'
[IO.File]::WriteAllText((Join-Path $s.Out 'otzaria-library.part-002'), 'XXXXXXXXXXXXXXXX')
$null = Assert-Outcome 'placed part tampered' $s $StrictExe (Merge $good @{ 'output' = 'fail'; 'output.key' = 'VerifyMismatch'; 'verifier.runs' = '6' })
Assert-That 'the tampered placed part was deleted' (-not (Test-Path (Join-Path $s.Out 'otzaria-library.part-002')))
Assert-That 'the good placed part was kept' (Test-Path (Join-Path $s.Out 'otzaria-library.part-001'))

$s = New-Scenario 'tampered-output-exe'
[IO.File]::WriteAllText((Join-Path $s.Out 'otzaria-windows.exe'), 'malware')
$null = Assert-Outcome 'placed installer tampered' $s $StrictExe (Merge $good @{ 'output' = 'fail'; 'output.key' = 'VerifyMismatch'; 'verifier.runs' = '6' })
Assert-That 'the tampered placed installer was deleted' (-not (Test-Path (Join-Path $s.Out 'otzaria-windows.exe')))

$s = New-Scenario 'missing-output-part'
Remove-Item (Join-Path $s.Out 'otzaria-library.part-001')
$null = Assert-Outcome 'a placed part is missing' $s $StrictExe (Merge $good @{ 'output' = 'fail'; 'output.key' = 'VerifyUnreadable'; 'verifier.runs' = '3' })

# the joined whole installer is compared with the verified manifest's sha256 (no verifier run needed)
$s = New-Scenario 'tampered-output-whole'
[IO.File]::WriteAllText((Join-Path $s.Out 'otzaria-windows-full.exe'), 'joined, but not what the manifest says')
$null = Assert-Outcome 'joined whole installer tampered' $s $StrictExe (Merge $good @{ 'output' = 'fail'; 'output.key' = 'VerifyMismatch'; 'verifier.runs' = '2' })
Assert-That 'the bad joined installer was deleted' (-not (Test-Path (Join-Path $s.Out 'otzaria-windows-full.exe')))

$s = New-Scenario 'missing-output-whole'
Remove-Item (Join-Path $s.Out 'otzaria-windows-full.exe')
$null = Assert-Outcome 'joined whole installer is missing' $s $StrictExe (Merge $good @{ 'output' = 'fail'; 'output.key' = 'VerifyMismatch'; 'verifier.runs' = '2' })

# RunInstaller: only a verified installer is launched. The check runs before the cache and the output checks.
$s = New-Scenario 'run-single-good'; $s.Run = Join-Path $s.Out 'otzaria-windows.exe'
$null = Assert-Outcome 'run: good single installer' $s $StrictExe (Merge $good @{ 'run' = 'ok'; 'run.key' = ''; 'verifier.runs' = '4' })
$s = New-Scenario 'run-whole-good'; $s.Run = Join-Path $s.Out 'otzaria-windows-full.exe'
$null = Assert-Outcome 'run: good joined installer' $s $StrictExe (Merge $good @{ 'run' = 'ok'; 'run.key' = '' })
$s = New-Scenario 'run-single-bad'; $s.Run = Join-Path $s.Out 'otzaria-windows.exe'
[IO.File]::WriteAllText($s.Run, 'malware')
$null = Assert-Outcome 'run: tampered single installer is refused' $s $StrictExe @{ 'run' = 'fail'; 'run.key' = 'VerifyMismatch' }
Assert-That 'the refused installer was deleted' (-not (Test-Path $s.Run))
$s = New-Scenario 'run-whole-bad'; $s.Run = Join-Path $s.Out 'otzaria-windows-full.exe'
[IO.File]::WriteAllText($s.Run, 'malware')
$null = Assert-Outcome 'run: tampered joined installer is refused' $s $StrictExe @{ 'run' = 'fail'; 'run.key' = 'VerifyMismatch' }
Assert-That 'the refused joined installer was deleted' (-not (Test-Path $s.Run))
$s = New-Scenario 'run-unknown'; $s.Run = Join-Path $s.Out 'evil.exe'
[IO.File]::WriteAllText($s.Run, 'malware')
$null = Assert-Outcome 'run: a file the signed list does not cover' $s $StrictExe @{ 'run' = 'fail'; 'run.key' = 'VerifyFailed' }
Assert-That 'an unknown installer is not deleted, only refused' (Test-Path $s.Run)
$s = New-Scenario 'run-after-refused-load' -Tag '9.9.9'; $s.Run = Join-Path $s.Out 'otzaria-windows.exe'
$null = Assert-Outcome 'run: nothing is offered after a refused load' $s $StrictExe (Refused 'VerifyWrongRelease' '14')

Write-Host '=== empty pin: signature enforcement disabled ==='
$emptyGood = @{ 'strict' = '0'; 'load' = 'ok'; 'load.key' = ''; 'components' = '5'; 'cache' = 'ok'; 'output' = 'ok'; 'verifier.runs' = '0'; 'signature.fetches' = '0' }
$null = Assert-Outcome 'empty pin, good release' (New-Scenario 'empty-good') $EmptyExe $emptyGood
# every signature problem is invisible to the unchanged behaviour: nothing fetched, nothing run
$s = New-Scenario 'empty-everything-wrong' -SumsSig 'SHA256SUMS.attacker.asc' -Key 'attacker-key.asc' -Tag '9.9.9'
Remove-Item -LiteralPath $s.Rel -Recurse -Force   # no release folder at all: the empty assistant must not need it
[IO.File]::WriteAllText((Join-Path $s.Cache 'otzaria-library.part-001'), 'XXXXXXXXXXXXXXXX')
[IO.File]::WriteAllText((Join-Path $s.Out 'otzaria-windows.exe'), 'malware')
$null = Assert-Outcome 'empty pin, nothing signed, files tampered' $s $EmptyExe $emptyGood
$s = New-Scenario 'empty-tampered-manifest' -Manifest 'otzaria-release-manifest.tampered.json'
$null = Assert-Outcome 'empty pin, tampered legacy manifest' $s $EmptyExe $emptyGood
$s = New-Scenario 'empty-run'; $s.Run = Join-Path $s.Out 'evil.exe'
$null = Assert-Outcome 'empty pin, run target is not checked' $s $EmptyExe (Merge $emptyGood @{ 'run' = 'ok' })

$s = New-Scenario 'cache-lease'
$r = Invoke-Assistant -Exe $EmptyExe -S $s -CacheProbe
Assert-That 'cache probe allowed separate output and acquired a real lease' (
  $r['done'] -eq '1' -and $r['inside'] -eq 'fail' -and $r['lease'] -eq 'ok')
Assert-That 'exclusive lease was detected and removed on close' (
  $r['locked'] -eq 'ok' -and $r['released'] -eq 'ok')

$s = New-Scenario 'cache-junction-and-busy'
$s.Out = Join-Path $s.Dir 'cache-alias'
New-Item -ItemType Junction -Path $s.Out -Target $s.Cache | Out-Null
$leases = @()
try {
  foreach ($i in 1..32) {
    $lease = Join-Path $s.Cache ".assistant-$i.lease"
    $leases += [IO.File]::Open($lease, 'CreateNew', 'ReadWrite', 'None')
  }
  $r = Invoke-Assistant -Exe $EmptyExe -S $s -CacheProbe
  Assert-That 'cache junction was identified and occupied leases were refused' (
    $r['done'] -eq '1' -and $r['inside'] -eq 'ok' -and $r['lease'] -eq 'fail')
} finally {
  foreach ($lease in $leases) { $lease.Dispose() }
}

$s = New-Scenario 'cache-root-ownership'
$profile = Join-Path $s.Dir 'profile'
$base = Join-Path $profile 'Otzaria\DownloadAssistant'
$managed = Join-Path $base 'managed-cache'
$downloads = Join-Path $managed 'downloads-v1'
$legacy = Join-Path $base 'cache'
$null = New-Item -ItemType Directory -Path (Join-Path $legacy 'downloads-v1')
$userFile = Join-Path $legacy 'downloads-v1\user-file.txt'
[IO.File]::WriteAllText($userFile, 'user data')
$leaseFile = Join-Path $legacy 'downloads-v1\.assistant-1.lease'
[IO.File]::WriteAllText($leaseFile, 'user data')
$null = New-Item -ItemType Junction -Path $managed -Target $legacy
$r = Invoke-Assistant -Exe $EmptyExe -S $s -CacheProbe -CacheProfile $profile
Assert-That 'a redirected managed-cache ancestor never opens a lease in legacy' (
  $r['done'] -eq '1' -and $r['lease'] -eq 'fail' -and [IO.File]::ReadAllText($leaseFile) -eq 'user data')
[IO.Directory]::Delete($managed)
$null = New-Item -ItemType Directory -Path $managed
$null = New-Item -ItemType Junction -Path $downloads -Target (Split-Path $userFile)
$r = Invoke-Assistant -Exe $EmptyExe -S $s -CacheProbe -CacheProfile $profile
Assert-That 'a redirected downloads-v1 root never opens a lease in legacy' (
  $r['done'] -eq '1' -and $r['lease'] -eq 'fail' -and [IO.File]::ReadAllText($leaseFile) -eq 'user data')
[IO.Directory]::Delete($downloads)
$null = New-Item -ItemType Directory -Path $downloads
$unownedFile = Join-Path $downloads 'user-file.txt'
[IO.File]::WriteAllText($unownedFile, 'user data')
$r = Invoke-Assistant -Exe $EmptyExe -S $s -CacheProbe -CacheProfile $profile
Assert-That 'a pre-existing nonempty directory without an ownership marker is preserved' (
  $r['done'] -eq '1' -and $r['lease'] -eq 'fail' -and [IO.File]::ReadAllText($unownedFile) -eq 'user data')

[IO.File]::Delete($unownedFile)
[IO.Directory]::Delete($downloads)
$r = Invoke-Assistant -Exe $EmptyExe -S $s -CacheProbe -CacheProfile $profile
Assert-That 'a new cache is marked and accepts a lease' (
  $r['done'] -eq '1' -and $r['lease'] -eq 'ok' -and $r['released'] -eq 'ok')
$r = Invoke-Assistant -Exe $EmptyExe -S $s -CacheProbe -CacheProfile $profile
Assert-That 'a previously marked cache is reopened' (
  $r['done'] -eq '1' -and $r['lease'] -eq 'ok' -and $r['released'] -eq 'ok')

if ($LedgerExe) {
  $ledgerState = Join-Path $Work 'ledger-state.json'
  $seenSix = $false
  foreach ($sequence in 5, 6, 5, 7, 8, 4) {
    $name = "ledger-$sequence-$([Guid]::NewGuid().ToString('N').Substring(0, 6))"
    $scenario = New-Scenario $name
    $ledgerDir = Join-Path $Fixtures "ledger/meta-$sequence"
    $ledgerTag = (Get-Content -LiteralPath (Join-Path $ledgerDir 'issuance-tag.txt') -Raw).Trim()
    $priorState = if (Test-Path -LiteralPath $ledgerState) { [IO.File]::ReadAllText($ledgerState) } else { $null }
    Copy-Item (Join-Path $ledgerDir 'semantic-model.bin') (Join-Path $scenario.Cache 'semantic-model.bin')
    Copy-Item (Join-Path $ledgerDir 'semantic-model.bin') (Join-Path $scenario.Out 'semantic-model.bin')
    $result = Invoke-Assistant -Exe $LedgerExe -S $scenario -LedgerDir $ledgerDir -LedgerTag $ledgerTag -LedgerState $ledgerState
    $accepted = $sequence -eq 6 -or ($sequence -eq 5 -and -not $seenSix)
    $expectedCode = if ($accepted) { '0' } elseif ($sequence -eq 7) { '21' } else { '20' }
    $expectedCount = if ($accepted) { '5' } else { '4' }
    Assert-That "$name selects only accepted metadata" (
      $result['done'] -eq '1' -and $result['load'] -eq 'ok' -and
      $result['ledger.code'] -eq $expectedCode -and $result['components'] -eq $expectedCount)
    if ($accepted) {
      $sha = (Get-FileHash (Join-Path $ledgerDir 'semantic-model.bin') -Algorithm SHA256).Hash.ToLowerInvariant()
      Assert-That "$name uses the signed asset hash in the parsed component" (
        $result['component.4'] -eq 'semantic-model' -and $result['asset.4'] -eq "semantic-model.bin:$sha")
      Assert-That "$name verifies external semantic bytes before use" (
        $result['cache'] -eq 'ok' -and $result['output'] -eq 'ok')
      Assert-That "$name saves state" (Test-Path -LiteralPath $ledgerState)
    } else {
      Assert-That "$name omits the permanent semantic fallback" (
        -not ($result.Values -contains 'semantic-model-old'))
      Assert-That "$name preserves accepted state byte for byte" (
        [IO.File]::ReadAllText($ledgerState) -eq $priorState)
    }
    if ($sequence -eq 6) { $seenSix = $true }
  }
  $scenario = New-Scenario 'ledger-disabled'
  $unusedState = Join-Path $Work 'ledger-disabled-state.json'
  $result = Invoke-Assistant -Exe $StrictExe -S $scenario -LedgerDir (Join-Path $Fixtures 'ledger/meta-6') -LedgerTag 'unused' -LedgerState $unusedState
  Assert-That 'disabled ledger performs no fetch or state write' (
    $result['load'] -eq 'ok' -and $result['components'] -eq '5' -and
    $result['ledger.code'] -eq '-1' -and $result['ledger.fetches'] -eq '0' -and
    -not (Test-Path -LiteralPath $unusedState))

  $scenario = New-Scenario 'ledger-unavailable'
  $result = Invoke-Assistant -Exe $LedgerExe -S $scenario -LedgerDir (Join-Path $Work 'missing-document') -LedgerTag 'missing' -LedgerState $ledgerState
  Assert-That 'unavailable metadata omits old semantic components but permits the fixed app and library' (
    $result['load'] -eq 'ok' -and $result['components'] -eq '4' -and
    $result['cache'] -eq 'ok' -and $result['output'] -eq 'ok' -and
    -not ($result.Values -contains 'semantic-model-old'))

  $scenario = New-Scenario 'ledger-external-cache-mismatch'
  $ledgerDir = Join-Path $Fixtures 'ledger/meta-6'
  $ledgerTag = (Get-Content -LiteralPath (Join-Path $ledgerDir 'issuance-tag.txt') -Raw).Trim()
  $payload = [IO.File]::ReadAllBytes((Join-Path $ledgerDir 'semantic-model.bin'))
  $sha = (Get-FileHash (Join-Path $ledgerDir 'semantic-model.bin') -Algorithm SHA256).Hash.ToLowerInvariant()
  $payload[0] = $payload[0] -bxor 1
  [IO.File]::WriteAllBytes((Join-Path $scenario.Cache 'semantic-model.bin'), $payload)
  [IO.File]::WriteAllText((Join-Path $scenario.Cache 'semantic-model.bin.sha256'), "$sha  semantic-model.bin`n")
  Copy-Item (Join-Path $ledgerDir 'semantic-model.bin') (Join-Path $scenario.Out 'semantic-model.bin')
  $result = Invoke-Assistant -Exe $LedgerExe -S $scenario -LedgerDir $ledgerDir -LedgerTag $ledgerTag -LedgerState $ledgerState
  Assert-That 'accepted ledger cannot trust a matching cache marker over different bytes' (
    $result['ledger.code'] -eq '0' -and $result['cache'] -eq 'fail' -and $result['cache.key'] -eq 'VerifyMismatch' -and
    -not (Test-Path -LiteralPath (Join-Path $scenario.Cache 'semantic-model.bin')))

  $scenario = New-Scenario 'ledger-external-output-mismatch'
  Copy-Item (Join-Path $ledgerDir 'semantic-model.bin') (Join-Path $scenario.Cache 'semantic-model.bin')
  [IO.File]::WriteAllBytes((Join-Path $scenario.Out 'semantic-model.bin'), $payload)
  $result = Invoke-Assistant -Exe $LedgerExe -S $scenario -LedgerDir $ledgerDir -LedgerTag $ledgerTag -LedgerState $ledgerState
  Assert-That 'accepted ledger checks the produced semantic file' (
    $result['ledger.code'] -eq '0' -and $result['output'] -eq 'fail' -and $result['output.key'] -eq 'VerifyMismatch' -and
    -not (Test-Path -LiteralPath (Join-Path $scenario.Out 'semantic-model.bin')))
}

Write-Host ''
Write-Host '=== summary ==='
$summary | ForEach-Object { Write-Host $_ }
if ($env:GITHUB_STEP_SUMMARY) {
  Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Value ('```' + [Environment]::NewLine + ($summary -join [Environment]::NewLine) + [Environment]::NewLine + '```')
}
if ($failures.Count -gt 0) {
  Write-Host "FAILED: $($failures.Count) check(s)"
  $failures | ForEach-Object { Write-Host " - $_" }
  exit 1
}
Write-Host "all $($summary.Count) scenarios and their side-effect checks passed"
exit 0
