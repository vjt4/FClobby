param(
    [switch]$PrepareOnly,
    [switch]$ResetPrefs
)

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$sourcePackage = Join-Path $repoRoot 'nuggets-lobby'
$sourceInit = Join-Path $repoRoot 'init_nuggets.lua'
$sourceBootstrap = Join-Path $PSScriptRoot 'init_isolated.lua'

$testRoot = Join-Path $repoRoot '.nuggets-test'
$testBin = Join-Path $testRoot 'bin'
$testPackage = Join-Path $testRoot 'nuggets-lobby'
$testBootstrap = Join-Path $testBin 'init_isolated.lua'
$testLog = Join-Path $testRoot 'selective-random.log'

$fafBin = 'C:\ProgramData\FAForever\bin'
$fafExe = Join-Path $fafBin 'ForgedAlliance.exe'
$stockInit = Join-Path $fafBin 'init_faf.lua'
$prefsDir = Join-Path $env:LOCALAPPDATA 'Gas Powered Games\Supreme Commander Forged Alliance'
$sourcePrefs = Join-Path $prefsDir 'game.prefs'
$testPrefsName = 'nuggets-isolated-selective-random.prefs'
$testPrefs = Join-Path $prefsDir $testPrefsName

foreach ($required in @($sourcePackage, $sourceInit, $sourceBootstrap, $fafExe, $stockInit, $sourcePrefs)) {
    if (-not (Test-Path -LiteralPath $required)) {
        throw "Required test input is missing: $required"
    }
}

New-Item -ItemType Directory -Path $testBin -Force | Out-Null
New-Item -ItemType Directory -Path $testPackage -Force | Out-Null

# Refresh only the repo-local deployment. Nothing under ProgramData is written.
Copy-Item -LiteralPath $sourceInit -Destination (Join-Path $testBin 'init_nuggets.lua') -Force
Copy-Item -LiteralPath $sourceBootstrap -Destination $testBootstrap -Force
Copy-Item -LiteralPath (Join-Path $sourcePackage 'games') -Destination $testPackage -Recurse -Force
Copy-Item -LiteralPath (Join-Path $sourcePackage 'hook') -Destination $testPackage -Recurse -Force

# Use a separately named preference file so panel settings and window positions do
# not alter the normal profile. Preserve it between launches so Fight Club choices
# persist; -ResetPrefs explicitly recreates it. Sim mods are removed on creation.
if ($ResetPrefs -or -not (Test-Path -LiteralPath $testPrefs)) {
    Copy-Item -LiteralPath $sourcePrefs -Destination $testPrefs -Force
    $prefsText = [IO.File]::ReadAllText($testPrefs)
    $prefsText = [regex]::Replace(
        $prefsText,
        '(?m)^active_mods[ \t]*=[ \t]*\{[ \t]*\}[ \t]*$|(?ms)^active_mods\s*=\s*\{.*?^\}',
        'active_mods = {}',
        1
    )
    [IO.File]::WriteAllText($testPrefs, $prefsText, [Text.UTF8Encoding]::new($false))
}

Write-Host "Isolated Nuggets deployment prepared at: $testRoot"
Write-Host 'The installed FAF bin and installed nuggets-lobby package were not modified.'

if (-not $PrepareOnly) {
    $arguments = @(
        '/init', $testBootstrap,
        '/nobugreport',
        '/nomovie',
        '/debugLobby',
        '/showlog',
        '/log', $testLog,
        '/prefs', $testPrefsName,
        '/windowed', '1706', '1080',
        '/position', '0', '0',
        '/hostgame', 'UDP', '15000', 'SelectiveRandomHost', 'SelectiveRandomTest',
        '/maps/setons_clutch_-_faf_version.v0004/setons_clutch_-_faf_version_scenario.lua'
    )

    Start-Process -FilePath $fafExe -WorkingDirectory $fafBin -ArgumentList $arguments
    Write-Host "FAF launched with isolated log: $testLog"
}
