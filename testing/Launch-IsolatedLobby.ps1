param(
    [switch]$PrepareOnly,
    [switch]$ResetPrefs,
    [ValidateSet(1, 2, 3, 4, 8)]
    [int]$Instances = 1
)

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$sourcePackage = Join-Path $repoRoot 'FClobby'
$sourceInit = Join-Path $repoRoot 'init_fclobby.lua'
$sourceBootstrap = Join-Path $PSScriptRoot 'init_isolated.lua'

$testRoot = Join-Path $repoRoot '.fclobby-test'
$testBin = Join-Path $testRoot 'bin'
$testPackage = Join-Path $testRoot 'FClobby'
$testBootstrap = Join-Path $testBin 'init_isolated.lua'
$testLog = Join-Path $testRoot 'selective-random.log'
$clientLog = Join-Path $testRoot 'selective-random-client.log'
$stockClientLog = Join-Path $testRoot 'selective-random-stock-client.log'

$fafBin = 'C:\ProgramData\FAForever\bin'
$fafExe = Join-Path $fafBin 'ForgedAlliance.exe'
$stockInit = Join-Path $fafBin 'init_faf.lua'
$prefsDir = Join-Path $env:LOCALAPPDATA 'Gas Powered Games\Supreme Commander Forged Alliance'
$sourcePrefs = Join-Path $prefsDir 'game.prefs'
$testPrefsName = 'fc-isolated-selective-random.prefs'
$testPrefs = Join-Path $prefsDir $testPrefsName
$clientPrefsName = 'fc-isolated-selective-random-p2.prefs'
$clientPrefs = Join-Path $prefsDir $clientPrefsName
$stockClientPrefsName = 'fc-isolated-selective-random-p3.prefs'
$stockClientPrefs = Join-Path $prefsDir $stockClientPrefsName
$eightPlayerPrefs = @($testPrefs)
foreach ($playerNumber in 2..8) {
    $eightPlayerPrefs += Join-Path $prefsDir "fc-isolated-selective-random-p$playerNumber.prefs"
}

foreach ($required in @($sourcePackage, $sourceInit, $sourceBootstrap, $fafExe, $stockInit, $sourcePrefs)) {
    if (-not (Test-Path -LiteralPath $required)) {
        throw "Required test input is missing: $required"
    }
}

New-Item -ItemType Directory -Path $testBin -Force | Out-Null
New-Item -ItemType Directory -Path $testPackage -Force | Out-Null

# Refresh only the repo-local deployment. Nothing under ProgramData is written.
Copy-Item -LiteralPath $sourceInit -Destination (Join-Path $testBin 'init_fclobby.lua') -Force
Copy-Item -LiteralPath $sourceBootstrap -Destination $testBootstrap -Force
Copy-Item -LiteralPath (Join-Path $sourcePackage 'games') -Destination $testPackage -Recurse -Force
Copy-Item -LiteralPath (Join-Path $sourcePackage 'hook') -Destination $testPackage -Recurse -Force

# Use a separately named preference file so panel settings and window positions do
# not alter the normal profile. Preserve it between launches so Fight Club choices
# persist; -ResetPrefs explicitly recreates it. Sim mods are removed on creation.
foreach ($profile in $eightPlayerPrefs) {
    if ($ResetPrefs -or -not (Test-Path -LiteralPath $profile)) {
        Copy-Item -LiteralPath $sourcePrefs -Destination $profile -Force
        $prefsText = [IO.File]::ReadAllText($profile)
        $prefsText = [regex]::Replace(
            $prefsText,
            '(?m)^active_mods[ \t]*=[ \t]*\{[ \t]*\}[ \t]*$|(?ms)^active_mods\s*=\s*\{.*?^\}',
            'active_mods = {}',
            1
        )
        [IO.File]::WriteAllText($profile, $prefsText, [Text.UTF8Encoding]::new($false))
    }
    if ($Instances -eq 8) {
        $prefsText = [IO.File]::ReadAllText($profile)
        $prefsText = [regex]::Replace($prefsText, '(?m)(ui_scale\s*=\s*)[0-9.]+', '${1}1', 1)
        [IO.File]::WriteAllText($profile, $prefsText, [Text.UTF8Encoding]::new($false))
    }
}

Write-Host "Isolated FC deployment prepared at: $testRoot"
Write-Host 'The installed FAF bin and installed FClobby package were not modified.'

function Get-DisplayedRating([int]$PlayerNumber, [int]$PlayerCount) {
    if ($PlayerCount -le 1) { return 1000 }
    return [int][math]::Round(1000 + (($PlayerNumber - 1) * 700 / ($PlayerCount - 1)))
}

function Get-RatingMean([int]$PlayerNumber, [int]$PlayerCount) {
    # FAF displays conservative rating: mean - 3 * deviation.
    return (Get-DisplayedRating $PlayerNumber $PlayerCount) + 300
}

if (-not $PrepareOnly) {
    $windowWidth = if ($Instances -eq 8) { 1280 } elseif ($Instances -eq 4) { 2560 } else { 1706 }
    $windowHeight = if ($Instances -eq 4) { 1080 } else { 1080 }
    $arguments = @(
        '/init', $testBootstrap,
        '/nobugreport',
        '/nomovie',
        '/debugLobby',
        '/mean', "$(Get-RatingMean 1 $Instances)",
        '/deviation', '100',
        '/showlog',
        '/log', $testLog,
        '/prefs', $testPrefsName,
        '/windowed', "$windowWidth", "$windowHeight",
        '/position', '0', '0',
        '/hostgame', 'UDP', '15000', 'SelectiveRandomHost', 'SelectiveRandomTest',
        '/maps/setons_clutch_-_faf_version.v0004/setons_clutch_-_faf_version_scenario.lua'
    )
    if ($Instances -eq 8) {
        $arguments += @('/startspot', '1', '/UEF', '/team', '2')
    }

    Start-Process -FilePath $fafExe -WorkingDirectory $fafBin -ArgumentList $arguments
    Write-Host "FAF launched with isolated log: $testLog"

    if ($Instances -eq 2) {
        Start-Sleep -Seconds 5
        $clientArguments = @(
            '/init', $testBootstrap,
            '/nobugreport',
            '/nomovie',
            '/debugLobby',
            '/mean', "$(Get-RatingMean 2 $Instances)",
            '/deviation', '100',
            '/log', $clientLog,
            '/prefs', $clientPrefsName,
            '/windowed', '1706', '1080',
            '/position', '1707', '0',
            '/joingame', 'UDP', '127.0.0.1:15000', 'SelectiveRandomClient'
        )
        Start-Process -FilePath $fafExe -WorkingDirectory $fafBin -ArgumentList $clientArguments
        Write-Host "Second isolated instance launched with log: $clientLog"
    }

    if ($Instances -eq 3) {
        Start-Sleep -Seconds 5
        $clientArguments = @(
            '/init', $testBootstrap,
            '/nobugreport',
            '/nomovie',
            '/debugLobby',
            '/mean', "$(Get-RatingMean 2 $Instances)",
            '/deviation', '100',
            '/log', $clientLog,
            '/prefs', $clientPrefsName,
            '/windowed', '1706', '1080',
            '/position', '1707', '0',
            '/joingame', 'UDP', '127.0.0.1:15000', 'FightClubClient'
        )
        Start-Process -FilePath $fafExe -WorkingDirectory $fafBin -ArgumentList $clientArguments
        Write-Host "Fight Club client launched with log: $clientLog"

        Start-Sleep -Seconds 3
        $stockArguments = @(
            '/init', 'init_faf.lua',
            '/nobugreport',
            '/nomovie',
            '/debugLobby',
            '/mean', "$(Get-RatingMean 3 $Instances)",
            '/deviation', '100',
            '/log', $stockClientLog,
            '/prefs', $stockClientPrefsName,
            '/windowed', '1706', '1080',
            '/position', '3414', '0',
            '/joingame', 'UDP', '127.0.0.1:15000', 'StockClient'
        )
        Start-Process -FilePath $fafExe -WorkingDirectory $fafBin -ArgumentList $stockArguments
        Write-Host "Unmodified FAF client launched with log: $stockClientLog"
    }

    if ($Instances -eq 4) {
        Start-Sleep -Seconds 3
        for ($playerNumber = 2; $playerNumber -le 4; $playerNumber++) {
            $column = ($playerNumber - 1) % 2
            $row = [math]::Floor(($playerNumber - 1) / 2)
            $playerLog = Join-Path $testRoot "selective-random-p$playerNumber.log"
            $playerArguments = @(
                '/init', $testBootstrap,
                '/nobugreport',
                '/nomovie',
                '/debugLobby',
                '/mean', "$(Get-RatingMean $playerNumber $Instances)",
                '/deviation', '100',
                '/log', $playerLog,
                '/prefs', "fc-isolated-selective-random-p$playerNumber.prefs",
                '/windowed', "$windowWidth", "$windowHeight",
                '/position', "$($column * $windowWidth)", "$($row * $windowHeight)",
                '/joingame', 'UDP', 'localhost:15000', "FightClubP$playerNumber",
                '/startspot', "$playerNumber", '/UEF', '/team', "$((($playerNumber - 1) % 2) + 2)"
            )
            Start-Process -FilePath $fafExe -WorkingDirectory $fafBin -ArgumentList $playerArguments
            Write-Host "Fight Club player $playerNumber launched with log: $playerLog"
        }
    }

    if ($Instances -eq 8) {
        Start-Sleep -Seconds 3
        for ($playerNumber = 2; $playerNumber -le 8; $playerNumber++) {
            $isFightClub = $playerNumber -le 4
            $column = ($playerNumber - 1) % 4
            $row = [math]::Floor(($playerNumber - 1) / 4)
            $playerLog = Join-Path $testRoot "selective-random-p$playerNumber.log"
            $playerPrefsName = "fc-isolated-selective-random-p$playerNumber.prefs"
            $playerName = if ($isFightClub) { "FightClubP$playerNumber" } else { "StockP$playerNumber" }
            $playerInit = if ($isFightClub) { $testBootstrap } else { 'init_faf.lua' }
            $playerTeam = if ($playerNumber % 2 -eq 1) { '2' } else { '3' }
            $playerArguments = @(
                '/init', $playerInit,
                '/nobugreport',
                '/nomovie',
                '/debugLobby',
                '/mean', "$(Get-RatingMean $playerNumber $Instances)",
                '/deviation', '100',
                '/log', $playerLog,
                '/prefs', $playerPrefsName,
                '/windowed', "$windowWidth", "$windowHeight",
                '/position', "$($column * $windowWidth)", "$($row * $windowHeight)",
                '/joingame', 'UDP', 'localhost:15000', $playerName,
                '/startspot', "$playerNumber", '/UEF', '/team', $playerTeam
            )
            Start-Process -FilePath $fafExe -WorkingDirectory $fafBin -ArgumentList $playerArguments
            $clientType = if ($isFightClub) { 'Fight Club' } else { 'stock' }
            Write-Host "Player $playerNumber ($clientType) launched with log: $playerLog"
        }
    }
}
