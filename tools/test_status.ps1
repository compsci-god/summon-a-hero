# PC-side state shared by test.ps1 in all worktrees. Never write a credential or gh stderr.
$script:CloudStateDir = Join-Path ([Environment]::GetFolderPath('UserProfile')) '.agent-tools\automatoes-simulator'

function Invoke-TestStateLock {
    param([string]$Name, [scriptblock]$Body)
    $mutex = [Threading.Mutex]::new($false, "Local\Automatoes.Tests.$Name")
    $held = $false
    try {
        try { $held = $mutex.WaitOne([TimeSpan]::FromMinutes(5)) }
        catch [Threading.AbandonedMutexException] { $held = $true }
        if (-not $held) { throw "Timed out waiting for $Name" }
        & $Body
    } finally {
        if ($held) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
    }
}

function Write-TestStateFile {
    # Caller holds the key's mutex. Rename in the destination directory, including on PS 5.1.
    param([string]$Path, [string]$Text)
    $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path))
    $temp = "$Path.$([guid]::NewGuid().ToString('N')).tmp"
    try {
        [IO.File]::WriteAllText($temp, $Text, [Text.UTF8Encoding]::new($false))
        if ([IO.File]::Exists($Path)) { [IO.File]::Replace($temp, $Path, [NullString]::Value) }
        else { [IO.File]::Move($temp, $Path) }
    } finally {
        if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
    }
}

function Read-TestStateFile {
    param([string]$Path)
    if (-not [IO.File]::Exists($Path)) { return }
    try { return ([IO.File]::ReadAllText($Path) | ConvertFrom-Json) }
    catch { Write-Warning "Cannot read $Path ($($_.Exception.Message))" }
}

function Get-TestStatePrefix {
    param([string]$Target)
    return ($Target.ToLowerInvariant() -replace '/', '!')
}

function Get-CloudTestStatus {
    param([string]$Target, [string]$RunId, [string]$Token)
    $name = "$(Get-TestStatePrefix $Target)-$RunId"
    $path = Join-Path $script:CloudStateDir "test-status/$name.json"
    Invoke-TestStateLock -Name $name -Body {
        $age = ([DateTime]::UtcNow - [IO.File]::GetLastWriteTimeUtc($path)).TotalSeconds
        if ($age -ge 0 -and $age -lt 10) {
            $saved = Read-TestStateFile $path
            if ($saved -and $saved.Output) { return $saved }
        }
        $result = Invoke-CloudGh -Token $Token -Arguments @(
            'run','view',$RunId,'--repo',$Target,'--json','status,conclusion,displayTitle,url,jobs,attempt,headSha,updatedAt')
        if ($result.Code -eq 0 -and $result.Output) {
            try {
                $null = ($result.Output -join '') | ConvertFrom-Json
                $safe = @{ Code = 0; Output = @($result.Output); Error = @() }
                Write-TestStateFile $path ($safe | ConvertTo-Json -Compress)
            } catch { Write-Warning "Could not cache GitHub status ($($_.Exception.Message))" }
        }
        return $result
    }
}

function Get-CloudRunFile {
    param([string]$Target, [string]$RunId)
    Join-Path $script:CloudStateDir "test-runs/$(Get-TestStatePrefix $Target)-$RunId.json"
}

function Save-CloudDispatch {
    param([string]$Target, [string]$RunId, [string]$Key, [string]$Sha, [string]$Commit, [string]$Repo, [string]$TestArgs, [string[]]$Suites, $Predictions = $null)
    $record = [ordered]@{
        Repo = $Repo; Key = $Key; Sha = $Sha; Commit = $Commit; TestArgs = $TestArgs; Suites = @($Suites)
        Branch = $script:CloudBranchPrefix + $Key; Reported = 0
        Retry = $null; Logged = $false
        Predictions = $Predictions; Observed = $false
    }
    Write-TestStateFile (Get-CloudRunFile $Target $RunId) ($record | ConvertTo-Json -Depth 6 -Compress)
}

$script:TransientFailurePatterns = @(
    @{ Name = 'HTTP 429/502/503/504'; Pattern = '(?i)\bHTTP(?:/\d+(?:\.\d+)?)?\s+(?:429|502|503|504)\b' }
    @{ Name = 'HTTP 429/502/503/504 response'; Pattern = '(?i)returned an error:\s*\((?:429|502|503|504)\)' }
    @{ Name = 'HTTP 429/502/503/504 status'; Pattern = '(?i)\b(?:502\s+Bad\s+Gateway|503\s+(?:Service|Server)\s+Unavailable|504\s+Gateway\s+Time[- ]?out|429\s+Too\s+Many\s+Requests)\b' }
    @{ Name = 'Backend.max_conn'; Pattern = '(?i)\bBackend\.max_conn\b' }
    @{ Name = 'network error code'; Pattern = '\b(?:ECONNRESET|ETIMEDOUT|ECONNREFUSED|EAI_AGAIN|EPIPE|ENOTFOUND|ESOCKETTIMEDOUT|UND_ERR_CONNECT_TIMEOUT|UND_ERR_HEADERS_TIMEOUT|UND_ERR_SOCKET)\b' }
    @{ Name = 'connection error'; Pattern = '(?i)\bconnection\s+(?:reset|refused|aborted|closed|timed\s*out)\b|\b(?:The underlying connection was closed|Unable to connect to the remote server|The remote name could not be resolved|The operation has timed out|socket hang up|tls handshake timeout)\b' }
    @{ Name = 'Chromium network error'; Pattern = '\bnet::ERR_(?:CONNECTION_|TIMED_OUT|NAME_NOT_RESOLVED|NETWORK_|SOCKET_)[A-Z0-9_]*\b' }
    @{ Name = 'browser launch or crash'; Pattern = '(?i)\b(?:failed to launch\s+(?:the\s+)?(?:browser|chrome|chromium|edge|msedge|playwright)|(?:browser|chrome|chromium|edge|msedge)\s+(?:process\s+)?(?:exited|crashed|closed unexpectedly|failed to start)|The hidden browser stopped|render_game timed out|Target page, context or browser has been closed|DevToolsActivePort file doesn''t exist)\b|\bBrowserType\.launch:' }
    @{ Name = 'runner communication lost'; Pattern = '(?i)\b(?:runner(?: has)? lost communication|lost communication with the server)\b' }
)

function Find-CloudTransientFailure {
    param([string]$LogText)
    if ([string]::IsNullOrWhiteSpace($LogText)) { return '' }
    foreach ($entry in $script:TransientFailurePatterns) {
        $match = [regex]::Match($LogText, $entry.Pattern)
        if ($match.Success) {
            return "transient failure ($($entry.Name): $($match.Value.Trim()))"
        }
    }
    return ''
}

function Get-CloudInfraFailedSteps {
    # Returns failing non-'Run checks' step names, timed-out steps, or a sentinel when the job
    # failed without reporting a failing step (such as a runner crash).
    param([Parameter(Mandatory)] $Job)
    $failedSteps = @($Job.steps | Where-Object { $_.conclusion -in 'failure','timed_out' })
    if (-not $failedSteps.Count) { return @('no failed step reported') }
    $infra = foreach ($step in $failedSteps) {
        if ($step.conclusion -eq 'timed_out') { "$($step.name) (timed out)" }
        elseif ($step.name -cne 'Run checks') { $step.name }
    }
    return @($infra)
}

function Get-CloudRetryReason {
    param([Parameter(Mandatory)] $Job, [string]$LogText = '')
    $infraSteps = @(Get-CloudInfraFailedSteps -Job $Job)
    if ($infraSteps.Count) {
        return "$($Job.name): non-check step failed ($($infraSteps -join ', '))"
    }
    $transient = Find-CloudTransientFailure -LogText $LogText
    if ($transient) {
        return "$($Job.name): $transient"
    }
    return ''
}

function Get-CloudFirstFailures {
    param([string]$RunId, [object[]]$Jobs, $Runner, [string]$Token, [hashtable]$Logs = $null)
    foreach ($job in $Jobs) {
        $tests = @()
        $logOut = @{ Path = ''; Text = ''; Unavailable = $false }
        $checksRan = -not $job.steps -or @($job.steps | Where-Object { $_.name -ceq 'Run checks' -and $_.conclusion -notin 'skipped',$null,'' }).Count -gt 0
        if ($checksRan -and $job.name -match '^checks \(([\w-]+)\)$') {
            $tests = @(Read-CloudFailureLog -RunId $RunId -Runner $Runner -Suite $Matches[1] -Token $Token -LogOut $logOut)
        }
        if ($null -ne $Logs) {
            $Logs[$job.name] = $logOut
        }
        if (-not $tests.Count) {
            $step = @($job.steps | Where-Object { $_.conclusion -eq 'failure' } | ForEach-Object { $_.name })
            $tests = @("no test name in log (failed step: $($step -join ', '))")
        }
        [pscustomobject]@{ Job = $job.name; Tests = $tests }
    }
}

function Request-CloudTestRetry {
    # Never restart arbitrary historical runs checked by ID. Only a local dispatch receipt
    # authorizes a retry. The attempt and receipt protect against a stale cached first failure.
    # Only auto-retries when a non-'Run checks' step failed, a step timed out, the decrypted
    # failure log matches a transient infra/network/browser/runner pattern, or the caller
    # forces a retry with -ForceRetry or AUTOMATOES_FORCE_RETRY=1.
    param([string]$Target, [string]$RunId, $State, $Runner, [string]$Token, [switch]$ForceRetry)
    if ($State.status -ne 'completed' -or $State.conclusion -ne 'failure' -or $State.attempt -ne 1) { return $false }
    $file = Get-CloudRunFile $Target $RunId
    Invoke-TestStateLock -Name "retry-$RunId" -Body {
        $record = Read-TestStateFile $file
        if (-not $record -or $record.Key -cne $State.displayTitle) { return $false }
        if ($record.Retry) {
            if ($record.Retry.Refused) { return $false }
            if ([DateTime]::UtcNow -gt [IO.File]::GetLastWriteTimeUtc($file).AddMinutes(3)) {
                Write-Warning 'GitHub did not show a new attempt. Keeping the original failure.'
                return $false
            }
            return $true
        }
        $failed = @($State.jobs | Where-Object { $_.conclusion -eq 'failure' })
        if (-not $failed.Count -or @($State.jobs | Where-Object { $_.conclusion -eq 'cancelled' }).Count) { return $false }
        $logs = @{}
        $first = @(Get-CloudFirstFailures -RunId $RunId -Jobs $failed -Runner $Runner -Token $Token -Logs $logs)
        $forceEnv = ([string]$env:AUTOMATOES_FORCE_RETRY) -match '^(?i:1|true|yes)$'
        $retryReasons = @()
        if ($ForceRetry) {
            $retryReasons = @('forced retry requested (-ForceRetry)')
        } elseif ($forceEnv) {
            $retryReasons = @('forced retry requested (AUTOMATOES_FORCE_RETRY)')
        } else {
            foreach ($job in $failed) {
                $logText = if ($logs.ContainsKey($job.name)) { [string]$logs[$job.name].Text } else { '' }
                $reason = Get-CloudRetryReason -Job $job -LogText $logText
                if ($reason) { $retryReasons += $reason }
            }
        }
        if (-not $retryReasons.Count) {
            $failedNames = @($failed | ForEach-Object { $_.name }) -join ', '
            $anyUnavailable = @($failed | Where-Object { $logs.ContainsKey($_.name) -and $logs[$_.name].Unavailable }).Count -gt 0
            if ($anyUnavailable) {
                Write-Host "Skipping auto-retry for run $RunId`: failure in 'Run checks' ($failedNames); failure log unavailable to check for transient errors." -ForegroundColor Yellow
            } else {
                Write-Host "Skipping auto-retry for run $RunId`: deterministic failure in 'Run checks' ($failedNames)." -ForegroundColor Yellow
            }
            Write-Host "To force a retry: set AUTOMATOES_FORCE_RETRY=1 and re-run -CheckRun $RunId, or run: gh run rerun $RunId --failed --repo $Target" -ForegroundColor DarkGray
            return $false
        }
        Assert-PublicRunner -Target $Target -Token $Token
        $record.Retry = [pscustomobject]@{ First = $first; Head = $State.headSha; Refused = $false }
        Write-TestStateFile $file ($record | ConvertTo-Json -Depth 8 -Compress)
        $result = Invoke-CloudGh -Arguments @('run','rerun',$RunId,'--failed','--repo',$Target) -Token $Token
        if ($result.Code -ne 0) {
            $record.Retry.Refused = $true
            Write-TestStateFile $file ($record | ConvertTo-Json -Depth 8 -Compress)
            Write-Warning "GitHub refused the retry: $(Get-CloudResultErrorText -Result $result)"
            return $false
        }
        Write-Host "Retrying failed jobs once in run $RunId ($($retryReasons -join '; '))." -ForegroundColor Yellow
        return $true
    }
}

function Get-CloudFlakyJobs {
    param([string]$Target, [string]$RunId, $State)
    if ($State.attempt -lt 2) { return }
    $file = Get-CloudRunFile $Target $RunId
    Invoke-TestStateLock -Name "retry-$RunId" -Body {
        $record = Read-TestStateFile $file
        if (-not $record.Retry -or $record.Retry.Refused -or $record.Key -cne $State.displayTitle -or
            $record.Retry.Head -cne $State.headSha) { return }
        $passed = @($State.jobs | Where-Object { $_.conclusion -eq 'success' } | ForEach-Object { $_.name })
        $recovered = @($record.Retry.First | Where-Object { $_.Job -in $passed })
        if ($recovered.Count -and -not $record.Logged) {
            $rows = foreach ($item in $recovered) {
                "$([DateTime]::UtcNow.ToString('o')) $Target $RunId $(if ($record.Commit) { $record.Commit } else { $record.Sha }) FLAKY $($item.Job) $($item.Tests -join ', ')"
            }
            Invoke-TestStateLock -Name 'flaky-log' -Body {
                [IO.File]::AppendAllLines((Join-Path $script:CloudStateDir 'flaky-tests.log'), [string[]]$rows)
            }
            $record.Logged = $true
            Write-TestStateFile $file ($record | ConvertTo-Json -Depth 8 -Compress)
        }
        return $recovered
    }
}
