[CmdletBinding()]
param([Parameter(Mandatory)][ValidateSet('place','workspace')][string]$Suite)
$ErrorActionPreference='Stop'
if ($env:GITHUB_ACTIONS -ne 'true') {throw 'These checks run on GitHub Actions.'}
Set-Location (Split-Path -Parent $PSScriptRoot)
if ($Suite -eq 'workspace') {
    $checks=[ordered]@{
        'node'='node --test '+((Get-ChildItem tests -File -Filter '*.test.mjs' | ForEach-Object {"tests/$($_.Name)"}) -join ' ')
        'open-game'='powershell.exe -NoProfile -File tests/open-game.ps1'
        'setup'='powershell.exe -NoProfile -File tests/setup.ps1'
    }
} else {
    & rojo build default.project.json -o build.rbxl
    if ($LASTEXITCODE) {throw 'Rojo build failed.'}
    $checks=[ordered]@{
        'check'='powershell.exe -NoProfile -File tools/check.ps1 -SkipBuild'
    }
    if (Test-Path -LiteralPath 'tests/inGarden.luau') {
        $checks['garden']='lune run tests/inGarden.luau'
    }
    if (Test-Path -LiteralPath 'tests/pictures.mjs') {
        $checks['pictures']='node --test tests/pictures.mjs'
    }
    if (Test-Path -LiteralPath 'tests/place.luau') {
        $checks['lune']='lune run tests/place.luau'
    } else {
        foreach ($file in (Get-ChildItem tests -File -Filter '*.luau' | Sort-Object Name)) {
            $checks["lune-$($file.BaseName)"]="lune run tests/$($file.Name)"
        }
    }
}
# All start at once. When all are through their logs follow, or just those of the failed ones.
$running=foreach ($name in $checks.Keys) {
    $log=[IO.Path]::GetTempFileName()
    $process=Start-Process cmd.exe "/c $($checks[$name]) > `"$log`" 2>&1" -NoNewWindow -PassThru
    $null=$process.Handle # Without this the exit code is lost.
    [pscustomobject]@{name="$Suite/$name";log=$log;process=$process}
}
$running | ForEach-Object {$_.process.WaitForExit()}
$failed=@($running | Where-Object {$_.process.ExitCode})
foreach ($check in $running) {
    $line='suite {0} {1:F1}s{2}' -f $check.name,($check.process.ExitTime-$check.process.StartTime).TotalSeconds,$(if ($check -in $failed) {' failed'})
    Write-Host $line
    if (!$failed -or $check -in $failed) {[Console]::Write([IO.File]::ReadAllText($check.log))}
    if ($env:GAME_PUBLIC_SUMMARY) {Add-Content -LiteralPath $env:GAME_PUBLIC_SUMMARY $line -Encoding Ascii}
}
if ($failed) {throw "Failed: $($failed.name -join ', ')"}
