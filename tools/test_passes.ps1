# Observation only. Dispatch always gets the complete, unchanged suite list.
function Get-TestSnapshotOutput {
    param([string]$RepoRoot, [string[]]$Arguments)
    $result = Invoke-CloudGit -RepoRoot $RepoRoot -Arguments $Arguments
    if ($result.Code -ne 0) { throw "Cannot read snapshot: $(Get-CloudResultErrorText -Result $result)" }
    return $result.Output
}

function Get-TestPassKey {
    param([AllowEmptyCollection()][string[]]$Fields)
    $hash = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes(($Fields -join [char]0))
        return [BitConverter]::ToString($hash.ComputeHash($bytes)).Replace('-', '').ToLowerInvariant()
    } finally { $hash.Dispose() }
}

function Test-TestPassPathAffectsSuite {
    param([Parameter(Mandatory)][string]$Suite, [Parameter(Mandatory)][string]$Path)
    $normalized = $Path.Replace('\', '/')
    if ($Suite -ceq 'workspace') {
        return -not (
            $normalized -match '^(?:src/|\.cache/|design/|tests/flows/)' -or
            $normalized -match '^tests/[^/]+\.luau$' -or
            $normalized -match '^tests/pictures\.mjs$' -or
            $normalized -match '^(?:AGENTS\.md|CLAUDE\.md|rokit\.toml|stylua\.toml|selene\.toml|\.luaurc|default\.project\.json|\.gitignore)$'
        )
    }
    if ($Suite -ceq 'place') {
        return -not (
            $normalized -match '^(?:design/|\.agents/)' -or
            $normalized -match '^tests/[^/]+\.test\.mjs$' -or
            $normalized -match '^tests/(?:open-game|setup)\.ps1$' -or
            $normalized -match '^(?:AGENTS\.md|CLAUDE\.md|\.mcp\.json|t3\.json|Setup\.cmd|Setup T3\.cmd|\.gitignore)$'
        )
    }
    return $true
}

function Get-TestPassSuiteTree {
    param([Parameter(Mandatory)][string]$Suite, [AllowEmptyCollection()][string[]]$Entries)
    $matched = @(foreach ($entry in $Entries) {
        $tab = $entry.IndexOf("`t")
        if ($tab -lt 0) { continue }
        $path = $entry.Substring($tab + 1)
        if (Test-TestPassPathAffectsSuite -Suite $Suite -Path $path) { $entry }
    })
    return (Get-TestPassKey -Fields $matched)
}

function Get-TestPassFile {
    param([string]$Key)
    if ($Key -cnotmatch '^[0-9a-f]{64}$') { throw 'Invalid test pass key' }
    Join-Path $script:CloudStateDir "test-passes/$Key.json"
}

function New-TestPassWatch {
    param([string]$RepoRoot, [string]$Sha, [string]$TestArgs, [string[]]$Suites, [string]$Target, [string]$Token)
    if (-not $Suites.Count -or $TestArgs -notmatch '(^|\s)-Changed(\s|$)' -or
        $TestArgs -match '(^|\s)-(Only|Full|NoCache)(\s|$)') { return }
    if ($Sha -cnotmatch '^[0-9a-f]{40}$') { throw 'Missing dispatched commit' }

    # Hash only the tree entries that can affect each suite; unrecognized paths default to both.
    $entries = @(Get-TestSnapshotOutput $RepoRoot @('-c', 'core.quotepath=false', 'ls-tree', '-r', '--full-tree', $Sha))
    if (-not $entries.Count) { throw 'Empty revision tree' }
    $blob = Invoke-CloudGh -Arguments @('api',"repos/$Target/contents/.github/workflows/$($script:CloudWorkflow)?ref=main",'--jq','.sha') -Token $Token
    $workflowId = ($blob.Output -join '').Trim()
    if ($blob.Code -ne 0 -or $workflowId -cnotmatch '^[0-9a-f]{40}$') { throw 'Cannot read the public game workflow.' }
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $jobs = foreach ($suite in $Suites) {
        $job = "checks ($suite)"
        $suiteTree = Get-TestPassSuiteTree -Suite $suite -Entries $entries
        $key = Get-TestPassKey @('simulator-v2', $job, $TestArgs, $workflowId, $suiteTree)
        $prior = Read-TestStateFile (Get-TestPassFile $key)
        $age = $now - [long]$prior.Completed
        $hit = ($prior.Key -ceq $key -and $age -ge 0 -and $age -lt (3 * 86400))
        [pscustomobject]@{ Job = $job; Key = $key; Hit = $hit; PriorRun = $(if ($hit) { $prior.RunId }) }
    }
    return [pscustomobject]@{ Jobs = @($jobs); Workflow = $workflowId }
}

function Complete-TestPassWatch {
    param([string]$Target, [string]$RunId, $State, $Runner, [string]$Token)
    if ($State.status -ne 'completed') { return }
    $file = Get-CloudRunFile $Target $RunId
    Invoke-TestStateLock -Name "retry-$RunId" -Body {
        $record = Read-TestStateFile $file
        if (-not $record.Predictions -or $record.Observed -or $record.Key -cne $State.displayTitle) { return }
        $jobs = @($record.Predictions.Jobs)
        # Confirm which public workflow revision actually ran.
        $verified = ($State.headSha -ceq $record.Sha)
        if ($Runner -and $State.headSha -cmatch '^[0-9a-f]{40}$') {
            $blob = Invoke-CloudGh -Arguments @('api',"repos/$Target/contents/.github/workflows/$($script:CloudWorkflow)?ref=$($State.headSha)",'--jq','.sha') -Token $Token
            $verified = $blob.Code -eq 0 -and ($blob.Output -join '').Trim() -ceq $record.Predictions.Workflow
        }
        if (-not $verified) { Write-Warning 'Cannot confirm the workflow revision. No passes will be saved.' }
        $expected = @($jobs | ForEach-Object { $_.Job })
        $checks = @($State.jobs | Where-Object { $_.name -ne 'validate' -or $_.conclusion -ne 'skipped' })
        $actual = @($checks | ForEach-Object { $_.name })
        $complete = $expected.Count -eq $actual.Count -and @($expected | Where-Object { $_ -notin $actual }).Count -eq 0
        $clean = $verified -and $complete -and $State.conclusion -eq 'success' -and $State.attempt -eq 1 -and
            -not $record.Retry -and @($checks | Where-Object { $_.status -ne 'completed' -or $_.conclusion -ne 'success' }).Count -eq 0
        $completed = ([DateTimeOffset]$State.updatedAt).ToUnixTimeSeconds()
        $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
        $rows = foreach ($item in $jobs) {
            $job = $State.jobs | Where-Object { $_.name -ceq $item.Job } | Select-Object -First 1
            $outcome = if (-not $job -or $job.status -ne 'completed') { 'incomplete' }
                elseif ($record.Retry.First.Job -contains $item.Job -and $job.conclusion -eq 'success') { 'flaky' }
                else { $job.conclusion }
            $row = [ordered]@{
                RunId = $RunId; Job = $item.Job; Key = $item.Key; Hit = $item.Hit; PriorRun = $item.PriorRun
                Outcome = $outcome; RunResult = $State.conclusion; Verified = $verified; Completed = $completed
            }
            $row | ConvertTo-Json -Compress
        }
        Invoke-TestStateLock -Name 'test-passes' -Body {
            $dir = Join-Path $script:CloudStateDir 'test-passes'
            $null = [IO.Directory]::CreateDirectory($dir)
            [IO.File]::AppendAllLines((Join-Path $dir 'observed.log'), [string[]]$rows)
            if ($clean -and $completed -le $now -and ($now - $completed) -lt (3 * 86400)) {
                foreach ($item in $jobs) {
                    $path = Get-TestPassFile $item.Key
                    $old = Read-TestStateFile $path
                    if ([long]$old.Completed -ge $completed) { continue }
                    $pass = @{ RunId = $RunId; Key = $item.Key; Completed = $completed; Sha = $record.Sha; Job = $item.Job }
                    Write-TestStateFile $path ($pass | ConvertTo-Json -Compress)
                }
            }
        }
        $record.Observed = $true
        Write-TestStateFile $file ($record | ConvertTo-Json -Depth 8 -Compress)
    }
}

function Show-TestPassReport {
    $path = Join-Path $script:CloudStateDir 'test-passes/observed.log'
    $checked = 0
    $hits = 0
    $unknown = 0
    $contradictions = @()
    $seen = @{}
    if ([IO.File]::Exists($path)) {
        foreach ($line in [IO.File]::ReadLines($path)) {
            try { $row = $line | ConvertFrom-Json -ErrorAction Stop }
            catch { Write-Warning 'Unreadable observation in observed.log'; continue }
            $identity = "$($row.RunId)-$($row.Job)"
            if ($seen[$identity]) { continue }
            $seen[$identity] = $true
            $checked++
            if (-not $row.Hit) { continue }
            $hits++
            if ($row.Outcome -in @('failure','flaky','timed_out','action_required','startup_failure')) {
                $contradictions += "  Run $($row.RunId) $($row.Job) $($row.Outcome), predicted from $($row.PriorRun)"
            } elseif (-not $row.Verified -or $row.Outcome -ne 'success') { $unknown++ }
        }
    }
    Write-Host "Watch only. $hits of $checked jobs would have been skipped. No jobs were skipped."
    Write-Host "$($contradictions.Count) contradictions, $unknown unconfirmed predictions."
    foreach ($line in $contradictions) { Write-Host $line -ForegroundColor Yellow }
}
