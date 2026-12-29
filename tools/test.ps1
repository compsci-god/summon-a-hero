<#
.SYNOPSIS
Runs the test suites on GitHub's Windows runners. Exit code = number of failed suites.

.DESCRIPTION
Automatoes Simulator runs place and workspace together on the public GitHub runner.
-Changed compares this checkout with the merge base. -Full checks the whole revision.

.EXAMPLE
powershell -ExecutionPolicy Bypass -File tools\test.ps1 -Changed
powershell -ExecutionPolicy Bypass -File tools\test.ps1 -Changed -NoWait
powershell -ExecutionPolicy Bypass -File tools\test.ps1 -CheckRun 123456789
powershell -ExecutionPolicy Bypass -File tools\test.ps1 -CheckRun 123456789 -Wait
powershell -ExecutionPolicy Bypass -File tools\test.ps1 -Full
powershell -ExecutionPolicy Bypass -File tools\test.ps1 -DryRun
#>
[CmdletBinding()]
param(
    [string[]]$Only,
    [switch]$Changed,
    [switch]$Full,
    # Print the suites this run would start and change nothing.
    [switch]$DryRun,
    [switch]$NoCache,
    # Show observed reuse predictions. Does not dispatch a run or skip any tests.
    [switch]$CacheReport,
    [switch]$ListSuites,
    [switch]$NoWait,
    # Test the checkout as it is. Otherwise it is tested as merged with the current main.
    [switch]$Alone,
    # Send the checkout to GitHub without checking style, lint and types on this PC first.
    [switch]$NoCheck,
    # Check the status of a previously dispatched GitHub test run by numeric run ID. Exits 2 while
    # still running, 0 when all suites pass, or the failed suite count on failure (and deletes the
    # throwaway test-run/ branch once completed). While it runs, names each suite's state and
    # prints the logs of suites that already failed.
    [string]$CheckRun = '',
    # With -CheckRun: poll through the final result and any retry, for up to -WaitMinutes (default
    # 9, under a 10-minute tool call). Exits 2 if the run is still going when the time is up.
    [switch]$Wait,
    [double]$WaitMinutes = 9
)

$ErrorActionPreference = 'Stop'
$env:AUTOMATOES_NO_ELEVATE = '1'
. (Join-Path $PSScriptRoot 'test_cloud.ps1')
if ($CacheReport) {
    Show-TestPassReport
    exit 0
}
$allSuites = $script:TestSuites
$repoRoot = Split-Path -Parent $PSScriptRoot
$onlyGiven = $PSBoundParameters.ContainsKey('Only')
if (-not $onlyGiven) { $Only = $allSuites }
$Only = @($Only | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim().ToLowerInvariant() } |
    Where-Object { $_ })
$unknown = @($Only | Where-Object { $_ -notin $allSuites })
if ($unknown.Count -gt 0) {
    Write-Host "Unknown suite(s): $($unknown -join ', '). Use $($allSuites -join ', ')." -ForegroundColor Red
    exit 1
}

if (-not [string]::IsNullOrWhiteSpace($CheckRun)) {
    $cleanRunId = $CheckRun.Trim()
    if ($cleanRunId -notmatch '^\d+$') {
        Write-Host "Invalid -CheckRun '$CheckRun'. Pass the numeric GitHub Actions run ID printed by tools\test.ps1 -NoWait." -ForegroundColor Red
        exit 1
    }
    if (Test-OnTestRunner) {
        Write-Host '-CheckRun is only for checking a GitHub run from a PC, not inside GitHub Actions.' -ForegroundColor Red
        exit 1
    }
    exit (Get-CloudTestRunResult -RepoRoot $repoRoot -RunId $cleanRunId -Wait:$Wait -WaitMinutes $WaitMinutes)
}

if (-not $Full -and -not $NoCache -and -not $DryRun -and
    -not $onlyGiven) {
    $Changed = [switch]$true
}
if ($Changed) {
    $diffInfo = Get-ChangedRepoPaths -RepoRoot $repoRoot
    Write-Host "`n=== changed (against $($diffInfo.Base), merge base $($diffInfo.MergeBase.Substring(0, 7))) ===" -ForegroundColor Cyan
    if ($diffInfo.Paths.Count -eq 0) {
        Write-Host 'No files differ from the merge base, so there is nothing to run.'
        exit 0
    }
    foreach ($path in $diffInfo.Paths) { Write-Host "  $path" }
    Write-Host ''
    Write-Host ("Suites: {0}" -f ($Only -join ', '))
}

$requestedSuites = @($allSuites | Where-Object { $Only -contains $_ })
if ($requestedSuites.Count -ne $allSuites.Count) {
    throw 'The public game workflow runs place and workspace together. A partial run is unavailable.'
}
if ($ListSuites) {
    Write-Output ('SUITES=' + (@($Only) -join ','))
    exit 0
}
if ($DryRun) {
    Write-Host ("suites  {0}" -f ($requestedSuites -join ', '))
    Write-Host 'nothing was run (dry run)'
    exit 0
}

if (Test-OnTestRunner) { throw 'Game checks use tools/run-checks.ps1 on the public runner.' }
if (-not $NoCheck) {
    # These take seconds here and a whole run on GitHub.
    $check = Invoke-CloudNative -FilePath 'powershell' -TimeoutSeconds 300 -Arguments @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $PSScriptRoot 'check.ps1'), '-SkipBuild')
    if ($check.Code -ne 0) {
        @($check.Output) + @($check.Error) | Where-Object { $_ -notmatch '^\[(INFO|WARN)\]' } | Select-Object -Unique |
            Select-Object -Last 40 | ForEach-Object { Write-Host $_ }
        Write-Host 'RESULT: FAILED on this PC. Nothing was sent to GitHub. -NoCheck sends it anyway.' -ForegroundColor Red
        exit 1
    }
}
$cloudArgs = Get-CloudTestArgs -Only $Only -OnlyGiven $onlyGiven `
    -Changed $Changed.IsPresent -Full $Full.IsPresent -NoCache $NoCache.IsPresent
# Printed again at the end, where a caller that only reads the last lines still sees it.
$owners = if ($Changed) { node (Join-Path $PSScriptRoot 'owners.mjs') $diffInfo.MergeBase }
$owners | Out-Host
$code = Invoke-CloudTestRun -RepoRoot $repoRoot -TestArgs $cloudArgs -Suites $requestedSuites -NoWait:$NoWait -Alone:$Alone
$owners | Out-Host
exit $code
