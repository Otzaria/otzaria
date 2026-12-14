param(
    [Parameter(Mandatory = $true)][string]$Iscc,
    [Parameter(Mandatory = $true)][string]$VerifierExe,
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^[A-Fa-f0-9]{40}([ ,;]+[A-Fa-f0-9]{40})*$')]
    [string]$PinnedFingerprints,
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^[0-9A-Za-z.+_-]+$')][string]$ReleaseTag,
    [string]$SourceRoot = (Join-Path $PSScriptRoot '..\..\..'),
    [string]$WorkParent = [IO.Path]::GetTempPath()
)

$ErrorActionPreference = 'Stop'
$SourceRoot = (Resolve-Path -LiteralPath $SourceRoot).Path
$Iscc = (Resolve-Path -LiteralPath $Iscc).Path
$VerifierExe = (Resolve-Path -LiteralPath $VerifierExe).Path
$art = Join-Path $SourceRoot 'installer\assistant_art'
if (-not (Test-Path -LiteralPath (Join-Path $art 'assistant_art.isi'))) {
    throw 'Fetch the pinned installer art before the deferred-index compile test'
}

$work = Join-Path $WorkParent ('deferred-index-compile-' + [Guid]::NewGuid().ToString('N'))
$installer = Join-Path $work 'installer'
$output = Join-Path $work 'out'
New-Item -ItemType Directory -Path $installer, $output | Out-Null

function Invoke-Compile([string]$Name, [string[]]$Defines, [string]$ExpectedError = '') {
    Write-Host "::group::ISCC deferred index $Name"
    $lines = @(& $Iscc "/O$output" "/F$Name" @Defines (Join-Path $installer 'otzaria.iss') 2>&1)
    $code = $LASTEXITCODE
    $lines | Select-Object -Last 15 | ForEach-Object { Write-Host $_ }
    Write-Host '::endgroup::'
    if ($ExpectedError) {
        if ($code -eq 0 -or ($lines -join "`n") -notmatch [regex]::Escape($ExpectedError)) {
            throw "Expected '$ExpectedError' for $Name, received exit $code"
        }
        $global:LASTEXITCODE = 0
    } elseif ($code -ne 0 -or -not (Test-Path -LiteralPath (Join-Path $output "$Name.exe"))) {
        throw "Deferred-index installer $Name did not compile (exit $code)"
    }
}

try {
    # Compile the actual installer code; the tiny app/tool payloads are never executed.
    Get-ChildItem -LiteralPath (Join-Path $SourceRoot 'installer') -File |
        Where-Object Extension -in '.iss', '.isl', '.ico', '.bmp', '.ps1' |
        Copy-Item -Destination $installer
    Copy-Item -LiteralPath $art -Destination (Join-Path $installer 'assistant_art') -Recurse
    $releaseTools = Join-Path $work 'tool\release'
    New-Item -ItemType Directory -Path $releaseTools | Out-Null
    Copy-Item -LiteralPath (Join-Path $SourceRoot 'tool\release\assemble_split_asset.ps1') -Destination $releaseTools
    foreach ($arch in 'x64', 'arm64') {
        $app = Join-Path $work "build\windows\$arch\runner\Release"
        New-Item -ItemType Directory -Path $app | Out-Null
        Set-Content -LiteralPath (Join-Path $app 'otzaria.exe') -Value 'compile fixture, never execute' -Encoding utf8
    }
    foreach ($name in 'zstd.exe', '7za.exe') {
        Set-Content -LiteralPath (Join-Path $installer $name) -Value 'compile fixture, never execute' -Encoding utf8
    }
    $verifier = Join-Path $installer 'otzaria_verify.exe'
    Copy-Item -LiteralPath $VerifierExe -Destination $verifier
    Set-Content -LiteralPath (Join-Path $installer 'library.manifest.json') -Value '{"compileFixture":true}' -Encoding utf8
    $embedded = Join-Path $installer 'library_index.manifest.json'
    $identity = @("/DReleaseTag=$ReleaseTag", "/DPinnedFingerprints=$PinnedFingerprints", "/DVerifierExe=$verifier")
    foreach ($arch in 'x64', 'arm64') {
        if (Test-Path -LiteralPath $embedded) { Remove-Item -LiteralPath $embedded }
        Invoke-Compile "$arch-deferred" (@("/DAppArch=$arch") + $identity)
        Set-Content -LiteralPath $embedded -Value '{"compileFixture":true}' -Encoding utf8
        Invoke-Compile "$arch-embedded" (@("/DAppArch=$arch") + $identity)
    }
    Invoke-Compile 'missing-tag' @("/DPinnedFingerprints=$PinnedFingerprints", "/DVerifierExe=$verifier") 'ReleaseTag is required'
    Invoke-Compile 'missing-pins' @("/DReleaseTag=$ReleaseTag", "/DVerifierExe=$verifier") 'PinnedFingerprints is required'
    Invoke-Compile 'missing-verifier' @("/DReleaseTag=$ReleaseTag", "/DPinnedFingerprints=$PinnedFingerprints", "/DVerifierExe=$work\absent\otzaria_verify.exe") 'VerifierExe must name'
    Write-Host 'Deferred-index installers: four native compiles and three fail-closed preprocessor checks passed.'
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force
}
