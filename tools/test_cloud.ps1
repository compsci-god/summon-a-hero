# Simulator uses the Automatoes dispatcher with the existing game-checks.yml contract.
. (Join-Path $PSScriptRoot 'test_seal.ps1')
. (Join-Path $PSScriptRoot 'test_status.ps1')
. (Join-Path $PSScriptRoot 'test_passes.ps1')

$script:CloudWorkflow = 'game-checks.yml'
$script:GameProject = 'two'
$script:CloudBranchPrefix = 'test-run/'
# Untracked files inside these folders are shipped with a dirty snapshot (new tests, new modules).
$script:CloudCodeRoots = @('src', 'tests', 'tools', 'assets', '.github', '.agents')
$script:TestSuites = @('place','workspace')

function Test-OnTestRunner {
    # True on a GitHub runner, the only place test suites run.
    return $env:GITHUB_ACTIONS -eq 'true'
}

function ConvertTo-CloudArgument([string]$Value) {
    # One argument for a Windows command line (the C runtime parsing rules git and gh use).
    if ($Value -ne '' -and $Value -notmatch '[\s"]') { return $Value }
    $escaped = [regex]::Replace($Value, '(\\*)"', { param($m) $m.Groups[1].Value * 2 + '\"' })
    $escaped = [regex]::Replace($escaped, '(\\+)$', { param($m) $m.Groups[1].Value * 2 })
    return '"' + $escaped + '"'
}

function Invoke-CloudNative {
    <#
    Runs git or gh with a time limit. Output is stdout only; stderr is kept apart in Error, so a
    warning (an update notice) never breaks the JSON read from Output. A call that passes the limit
    is killed and returns code 124, so no single call can hang the run.
    #>
    param(
        [Parameter(Mandatory)] [string]$FilePath,
        [Parameter(Mandatory)] [string[]]$Arguments,
        [int]$TimeoutSeconds = 120,
        [hashtable]$Environment = $null
    )
    $exe = (Get-Command $FilePath -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    $info = New-Object Diagnostics.ProcessStartInfo $exe
    $info.Arguments = (@($Arguments | ForEach-Object { ConvertTo-CloudArgument $_ }) -join ' ')
    $info.WorkingDirectory = (Get-Location -PSProvider FileSystem).ProviderPath
    $info.UseShellExecute = $false
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.RedirectStandardInput = $true
    $info.CreateNoWindow = $true
    $info.StandardOutputEncoding = [Text.Encoding]::UTF8
    $info.StandardErrorEncoding = [Text.Encoding]::UTF8
    # Never wait on a prompt or an update check.
    $info.EnvironmentVariables['GH_PROMPT_DISABLED'] = '1'
    $info.EnvironmentVariables['GH_NO_UPDATE_NOTIFIER'] = '1'
    $info.EnvironmentVariables['GIT_TERMINAL_PROMPT'] = '0'
    if ($null -ne $Environment) {
        foreach ($entry in $Environment.GetEnumerator()) {
            $info.EnvironmentVariables[[string]$entry.Key] = [string]$entry.Value
        }
    }
    $process = [Diagnostics.Process]::Start($info)
    try {
        $process.StandardInput.Close()
        $out = $process.StandardOutput.ReadToEndAsync()
        $err = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
            try { $process.Kill() } catch { }
            $process.WaitForExit(5000) | Out-Null
            return [pscustomobject]@{ Code = 124; Output = @(); Error = @("timed out after $TimeoutSeconds s") }
        }
        # Bound pipe drain so an orphaned grandchild inheriting stdout/stderr can never hang WaitForExit().
        $outText = if ($out.Wait(5000)) { $out.Result } else { '' }
        $errText = if ($err.Wait(5000)) { $err.Result } else { '' }
        $split = { param($text) @($text -split "`r?`n" | Where-Object { $_ -ne '' }) }
        return [pscustomobject]@{
            Code   = $process.ExitCode
            Output = (& $split $outText)
            Error  = (& $split $errText)
        }
    } finally {
        $process.Dispose()
    }
}

function Invoke-CloudGit {
    param([Parameter(Mandatory)] [string]$RepoRoot, [Parameter(Mandatory)] [string[]]$Arguments, [int]$TimeoutSeconds = 120)
    return Invoke-CloudNative -FilePath 'git' -Arguments (@('-C', $RepoRoot) + $Arguments) -TimeoutSeconds $TimeoutSeconds
}

function Invoke-CloudGh {
    param(
        [Parameter(Mandatory)] [string[]]$Arguments,
        [int]$TimeoutSeconds = 120,
        [string]$Token = ''
    )
    $envOverrides = $null
    if (-not [string]::IsNullOrWhiteSpace($Token)) {
        $envOverrides = @{ GH_TOKEN = $Token }
    }
    return Invoke-CloudNative -FilePath 'gh' -Arguments $Arguments -TimeoutSeconds $TimeoutSeconds -Environment $envOverrides
}

function Get-CloudResultErrorText {
    # Extracts the trailing non-empty error/output line(s) from an Invoke-Cloud* result, falling
    # back to DefaultMessage when neither stream produced text.
    param(
        [Parameter(Mandatory)] $Result,
        [int]$LastLines = 1,
        [string]$Separator = ' | ',
        [AllowEmptyString()] [string]$DefaultMessage = ''
    )
    $parts = @($Result.Error + $Result.Output | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($parts.Count -gt 0) {
        return (@($parts | Select-Object -Last $LastLines) -join $Separator)
    }
    return $DefaultMessage
}

function Resolve-CloudGitShaResult {
    # Validates a 40-hex git object SHA returned by write-tree/commit-tree and formats a concise
    # failure detail when the command failed or returned invalid output.
    param(
        [Parameter(Mandatory)] $Result,
        [Parameter(Mandatory)] [string]$CommandName
    )
    $sha = ($Result.Output -join '').Trim()
    if ($Result.Code -eq 0 -and $sha -match '^[0-9a-f]{40}$') {
        return [pscustomobject]@{ Ok = $true; Sha = $sha; Detail = '' }
    }
    $errText = Get-CloudResultErrorText -Result $Result -LastLines 3
    $detail = if ($errText) { "git $CommandName failed: $errText" } else { "git $CommandName failed (exit $($Result.Code))" }
    return [pscustomobject]@{ Ok = $false; Sha = ''; Detail = $detail }
}

function Get-CloudSnapshotPaths {
    # New files that belong in a test snapshot (untracked and not ignored, or staged but not yet
    # committed): only those under the code roots.
    param([Parameter(Mandatory)] [string]$RepoRoot)
    $list = Invoke-CloudGit -RepoRoot $RepoRoot -Arguments @('ls-files', '--others', '--exclude-standard')
    if ($list.Code -ne 0) { return @() }
    # A new file that is staged but not committed is neither untracked nor seen by 'add -u' on an
    # index read from HEAD, so it is named here too, or the snapshot would leave it out.
    $staged = Invoke-CloudGit -RepoRoot $RepoRoot -Arguments @('diff', '--cached', '--no-renames', '--name-only', '--diff-filter=A')
    $paths = @($list.Output)
    if ($staged.Code -eq 0) { $paths += @($staged.Output) }
    return @($paths | Where-Object { $_ } | Where-Object {
        $first = ($_ -split '/')[0]
        $first -in $script:CloudCodeRoots
    })
}

function Get-CloudTestMap {
    # This PC's copy of the map as a place file. The garden can only be tested with it.
    param([Parameter(Mandatory)] [string]$RepoRoot)
    $read = Invoke-CloudNative -FilePath 'node' -Arguments @((Join-Path $RepoRoot 'tools\map.mjs'), 'place')
    try {
        if ($read.Code -ne 0) { throw (Get-CloudResultErrorText $read) }
        $map = ($read.Output -join '') | ConvertFrom-Json
    } catch { return [pscustomobject]@{ File = ''; Note = "Garden: not tested, because the map could not be read. $($_.Exception.Message)" } }
    if (-not $map) {
        return [pscustomobject]@{ File = ''; Note = 'Garden: not tested, because this PC has no copy of the map. Run node tools/map.mjs to save one.' }
    }
    return [pscustomobject]@{ File = $map.file; Note = "Garden: tested on this PC's copy of the map, saved $($map.saved)" }
}

function Write-CloudTree {
    # A tree made with a temporary index, so the checkout's own index stays as it is.
    param([Parameter(Mandatory)] [string]$RepoRoot, [Parameter(Mandatory)] [object[]]$Steps)
    $indexFile = Join-Path ([IO.Path]::GetTempPath()) ('automatoes-cloud-index-' + [guid]::NewGuid().ToString('N'))
    $previousIndex = $env:GIT_INDEX_FILE
    try {
        $env:GIT_INDEX_FILE = $indexFile
        foreach ($step in $Steps) {
            $r = Invoke-CloudGit -RepoRoot $RepoRoot -Arguments $step
            if ($r.Code -ne 0) {
                return [pscustomobject]@{ Ok = $false; Sha = ''; Detail = "git $($step[0]) failed: $(Get-CloudResultErrorText -Result $r)" }
            }
        }
        $write = Invoke-CloudGit -RepoRoot $RepoRoot -Arguments @('write-tree')
        return Resolve-CloudGitShaResult -Result $write -CommandName 'write-tree'
    } finally {
        if ($null -eq $previousIndex) { Remove-Item Env:GIT_INDEX_FILE -ErrorAction SilentlyContinue }
        else { $env:GIT_INDEX_FILE = $previousIndex }
        Remove-Item -LiteralPath $indexFile -Force -ErrorAction SilentlyContinue
    }
}

function Write-CloudCommit {
    param([Parameter(Mandatory)] [string]$RepoRoot, [Parameter(Mandatory)] [string]$Tree, [Parameter(Mandatory)] [string[]]$Parents)
    $arguments = @('-c', 'user.name=Automatoes Tests', '-c', 'user.email=automatoes@localhost',
        '-c', 'commit.gpgsign=false', 'commit-tree', $Tree, '-m', 'Automatoes test snapshot')
    foreach ($parent in $Parents) { $arguments += @('-p', $parent) }
    $commit = Invoke-CloudGit -RepoRoot $RepoRoot -Arguments $arguments
    return Resolve-CloudGitShaResult -Result $commit -CommandName 'commit-tree'
}

function Join-CloudMain {
    # The files as they would be after merging into main. A branch that passed alone can still break
    # main when main moved on in the meantime. Tree stays empty when there is nothing to merge.
    param([Parameter(Mandatory)] [string]$RepoRoot, [Parameter(Mandatory)] [string]$Commit)
    $fetch = Invoke-CloudGit -RepoRoot $RepoRoot -Arguments @('fetch', '--quiet', '--no-tags', 'origin', '+refs/heads/main:refs/remotes/origin/main')
    $read = Invoke-CloudGit -RepoRoot $RepoRoot -Arguments @('rev-parse', '--verify', 'refs/remotes/origin/main')
    $main = Resolve-CloudGitShaResult -Result $read -CommandName 'rev-parse'
    if (-not $main.Ok) { return [pscustomobject]@{ Tree = ''; Main = ''; Note = "Main: not merged in. $($main.Detail)" } }
    $name = "main at $($main.Sha.Substring(0, 7))"
    if ($fetch.Code -ne 0) { $name += ', which may be old because it could not be fetched' }
    if ((Invoke-CloudGit -RepoRoot $RepoRoot -Arguments @('merge-base', '--is-ancestor', $main.Sha, $Commit)).Code -eq 0) {
        return [pscustomobject]@{ Tree = ''; Main = $main.Sha; Note = "Main: already contains $name" }
    }
    $merge = Invoke-CloudGit -RepoRoot $RepoRoot -Arguments @('merge-tree', '--write-tree', '--name-only', '--no-messages', $Commit, $main.Sha)
    if ($merge.Code -eq 1) {
        $files = @($merge.Output | Select-Object -Skip 1) -join ', '
        return [pscustomobject]@{ Tree = ''; Main = $main.Sha; Note = "Main: tested without it, because of conflicts with $name in $files" }
    }
    $tree = Resolve-CloudGitShaResult -Result $merge -CommandName 'merge-tree'
    if (-not $tree.Ok) { return [pscustomobject]@{ Tree = ''; Main = $main.Sha; Note = "Main: tested without it. $($tree.Detail)" } }
    return [pscustomobject]@{ Tree = $tree.Sha; Main = $main.Sha; Note = "Main: tested as merged with $name" }
}

function New-CloudSourceCommit {
    <#
    Sha is the commit to test, and Commit is the one its result counts for: HEAD when the tree is
    clean, else a snapshot of it (tracked edits plus Get-CloudSnapshotPaths), parented on HEAD so
    -Changed sees the same diff. What gets tested can have main merged in and carries the map as
    .cache/map.rbxl, because the map isn't in Git.
    #>
    param([Parameter(Mandatory)] [string]$RepoRoot, [string]$Map = '', [switch]$Alone)

    $head = Invoke-CloudGit -RepoRoot $RepoRoot -Arguments @('rev-parse', 'HEAD')
    if ($head.Code -ne 0) { return [pscustomobject]@{ Ok = $false; Detail = 'git rev-parse HEAD failed' } }
    $own = ($head.Output -join '').Trim()

    $untracked = @(Get-CloudSnapshotPaths -RepoRoot $RepoRoot)
    $tracked = Invoke-CloudGit -RepoRoot $RepoRoot -Arguments @('status', '--porcelain', '--untracked-files=no')
    $trackedDirty = @($tracked.Output | Where-Object { $_.Trim() }).Count -gt 0
    $edited = $trackedDirty -or $untracked.Count -gt 0
    if ($edited) {
        $steps = @(, @('read-tree', 'HEAD')) + @(, @('add', '-u'))
        if ($untracked.Count -gt 0) { $steps += , (@('add', '--') + $untracked) }
        $tree = Write-CloudTree -RepoRoot $RepoRoot -Steps $steps
        if (-not $tree.Ok) { return [pscustomobject]@{ Ok = $false; Detail = $tree.Detail } }
        $snapshot = Write-CloudCommit -RepoRoot $RepoRoot -Tree $tree.Sha -Parents @($own)
        if (-not $snapshot.Ok) { return [pscustomobject]@{ Ok = $false; Detail = $snapshot.Detail } }
        $own = $snapshot.Sha
    }

    $sha = $own
    $files = $own
    $parents = @($own)
    $note = 'Main: tested without it, as asked'
    if (-not $Alone) {
        $joined = Join-CloudMain -RepoRoot $RepoRoot -Commit $own
        $note = $joined.Note
        if ($joined.Tree) {
            $files = $joined.Tree
            $parents += $joined.Main
        }
    }
    if ($Map) {
        $blob = Invoke-CloudGit -RepoRoot $RepoRoot -Arguments @('hash-object', '-w', '--no-filters', '--', $Map)
        $blobRes = Resolve-CloudGitShaResult -Result $blob -CommandName 'hash-object'
        if (-not $blobRes.Ok) { return [pscustomobject]@{ Ok = $false; Detail = $blobRes.Detail } }
        $steps = @(, @('read-tree', $files)) + @(, @('update-index', '--add', '--cacheinfo', "100644,$($blobRes.Sha),.cache/map.rbxl"))
        $tree = Write-CloudTree -RepoRoot $RepoRoot -Steps $steps
        if (-not $tree.Ok) { return [pscustomobject]@{ Ok = $false; Detail = $tree.Detail } }
        $files = $tree.Sha
    }
    if ($files -ne $own) {
        $commit = Write-CloudCommit -RepoRoot $RepoRoot -Tree $files -Parents $parents
        if (-not $commit.Ok) { return [pscustomobject]@{ Ok = $false; Detail = $commit.Detail } }
        $sha = $commit.Sha
    }
    return [pscustomobject]@{ Ok = $true; Sha = $sha; Commit = $own; Snapshot = $edited; Note = $note; Detail = '' }
}

function Get-CloudTestArgs {
    # The local record keeps the requested switches alongside the run ID.
    param(
        [string[]]$Only,
        [bool]$OnlyGiven,
        [bool]$Changed,
        [bool]$Full,
        [bool]$NoCache
    )
    $list = @()
    if ($OnlyGiven) { $list += @('-Only', (($Only | Where-Object { $_ }) -join ',')) }
    if ($Changed) { $list += '-Changed' }
    if ($Full) { $list += '-Full' }
    if ($NoCache) { $list += '-NoCache' }
    if ($list.Count -eq 0) { $list += '-Full' }
    return ($list -join ' ')
}

function Get-ChangedRepoPaths {
    param([string]$RepoRoot)

    foreach ($base in 'origin/main','main') {
        $merge = Invoke-CloudGit $RepoRoot @('merge-base','HEAD',$base)
        if ($merge.Code -eq 0) { break }
    }
    if ($merge.Code -ne 0) { throw 'No merge base with origin/main or main.' }
    $sha = ($merge.Output -join '').Trim()
    $diff = Invoke-CloudGit $RepoRoot @('diff','--no-renames','--name-only',$sha,'--')
    $new = Invoke-CloudGit $RepoRoot @('ls-files','--others','--exclude-standard')
    if ($diff.Code -ne 0 -or $new.Code -ne 0) { throw 'Git could not list changes for this checkout.' }
    $paths = @(@($diff.Output) + @($new.Output) | Where-Object { $_ } | Sort-Object -Unique)
    return [pscustomobject]@{ Base = $base; MergeBase = $sha; Paths = $paths }
}

function Assert-CloudGitState {
    param([string]$RepoRoot)
    $gitDir = Invoke-CloudGit $RepoRoot @('rev-parse','--absolute-git-dir')
    if ($gitDir.Code -ne 0) { throw (Get-CloudResultErrorText $gitDir) }
    foreach ($name in 'rebase-merge','rebase-apply','MERGE_HEAD','CHERRY_PICK_HEAD','REVERT_HEAD') {
        if (Test-Path -LiteralPath (Join-Path ($gitDir.Output -join '') $name)) {
            throw "Unfinished Git operation in this checkout ($name). No tests started."
        }
    }
    $conflicts = Invoke-CloudGit $RepoRoot @('diff','--name-only','--diff-filter=U')
    if ($conflicts.Code -ne 0) { throw (Get-CloudResultErrorText $conflicts) }
    if ($conflicts.Output) { throw "Unresolved Git conflicts in $($conflicts.Output -join ', '). No tests started." }
}

function Find-CloudRunId {
    <#
    The id of the run named RunKey in an actions/runs API answer, or $null. Windows PowerShell's
    ConvertFrom-Json hands a JSON array over as one object, so a filter on a bare array matched every
    run at once and the wait loop polled a run id made of several ids forever. The runs are read
    from the object's workflow_runs property, and only a single numeric id is returned.
    #>
    param([string]$Json, [Parameter(Mandatory)] [string]$RunKey)
    try { $runs = @(($Json | ConvertFrom-Json).workflow_runs) } catch { return $null }
    $match = @($runs | Where-Object { $_.display_title -eq $RunKey }) | Select-Object -First 1
    if (-not $match) { return $null }
    $id = [string]$match.id
    if ($id -notmatch '^\d+$') { return $null }
    return $id
}

function Get-CloudDispatchRunId {
    # The run id from the URL `gh workflow run` prints for the run it created, or $null.
    param([string[]]$Lines)
    $match = [regex]::Match(($Lines -join "`n"), '/actions/runs/(\d+)')
    if ($match.Success) { return $match.Groups[1].Value }
    return $null
}

function Test-CloudCredentialsRejected {
    # gh can append login advice or a rate-limit hint after the actual HTTP error.
    # Never echo either stream when diagnosing authentication.
    param($Result)
    if ($null -eq $Result -or $Result.Code -eq 0) { return $false }
    $text = (@($Result.Error) + @($Result.Output)) -join " "
    return ($text -match '\bHTTP(?:/\d+(?:\.\d+)?)?\s+401\b|\bbad credentials\b|\binvalid (?:authentication )?token\b|\btoken (?:in GH_TOKEN )?is invalid\b')
}

function Test-CloudRateLimitError {
    <#
    Pure. Returns $true when a failed `gh` call result indicates a GitHub API rate limit
    (primary HTTP 403/429 rate limit exceeded, secondary/abuse rate limit, or GraphQL rate
    limit). Never matches non-rate-limit HTTP 403 permission errors or exit code 0 results.
    #>
    param($Result)

    if ($null -eq $Result) { return $false }
    if ($Result.Code -eq 0 -or (Test-CloudCredentialsRejected $Result)) { return $false }
    $combined = (@($Result.Error) + @($Result.Output) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) -join "`n"
    if (-not $combined) { return $false }
    return ($combined -imatch 'rate\s*limit(?:\s+already)?\s+exceeded|secondary\s+rate\s+limit|API\s+rate\s+limit|X-RateLimit-Remaining:\s*0|\bHTTP\s+429\b|too\s+many\s+requests')
}

function Test-CloudPollRateLimit {
    param($Result, [DateTime]$DeadlineUtc, [string]$LastNoticeKey, [string]$Token)

    $limited = Test-CloudRateLimitError $Result
    if ($limited) {
        $quota = Invoke-CloudGh -Arguments @('api','rate_limit') -TimeoutSeconds 30 -Token $Token
    }
    if ((Test-CloudCredentialsRejected $Result) -or ($limited -and (Test-CloudCredentialsRejected $quota))) {
        $why = if ($Token) { 'GitHub refused the test runner token' } else { 'GitHub refused the gh login' }
        return [pscustomobject]@{ Rejected = $true; Message = $why }
    }
    if (-not $limited) { return [pscustomobject]@{ IsRateLimited = $false } }

    $now = [DateTimeOffset]::UtcNow
    $reset = $null
    if ($quota.Code -eq 0) {
        try {
            $data = ($quota.Output -join '') | ConvertFrom-Json
            foreach ($bucket in @($data.resources.core, $data.resources.graphql, $data.rate)) {
                if ($bucket -and $null -ne $bucket.remaining -and $bucket.remaining -eq 0 -and $bucket.reset -gt 0) {
                    $reset = [DateTimeOffset]::FromUnixTimeSeconds([long]$bucket.reset)
                    break
                }
            }
        } catch { $reset = $null }
    }
    # Secondary limits don't always include a reset time.
    $delay = if ($reset) { [int][math]::Ceiling(($reset - $now).TotalSeconds) + 2 } else { 60 }
    $remaining = [int][math]::Ceiling(($DeadlineUtc - $now.UtcDateTime).TotalSeconds)
    $seconds = [math]::Min([math]::Max(0,$remaining), [math]::Max(5,[math]::Min(3660,$delay)))
    $key = if ($reset) { $reset.ToString('u') } else { 'unknown' }
    if ($key -ne $LastNoticeKey) {
        Write-Host "GitHub API rate limit. Reset time $key. Poll delay up to $seconds seconds." -ForegroundColor Yellow
    }
    return [pscustomobject]@{ IsRateLimited = $true; ResetUtc = $reset; WaitSeconds = $seconds; NoticeKey = $key }
}

function Resolve-CloudRunId {
    <#
    The id of the run a `gh workflow run` call just started, or $null. gh prints the new run's URL,
    so the id comes straight from the dispatch. Searching the run list by name lost runs: a queued
    run has no name yet and the list is only the newest page, so a long queue ran into the 10 minute
    search limit and the caller gave up on a run that then ran anyway. The search stays only for
    when gh prints no URL.
    #>
    param([Parameter(Mandatory)] $Dispatch, [Parameter(Mandatory)] [string]$Target, [Parameter(Mandatory)] [string]$RunKey, [string]$Token = '')
    $runId = Get-CloudDispatchRunId -Lines @($Dispatch.Output + $Dispatch.Error)
    if ($runId) { return $runId }
    $deadline = [DateTime]::UtcNow.AddMinutes(10)
    $nextSleepSeconds = 5
    $lastRateLimitNotice = ''
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $lastNote = 0
    while ([DateTime]::UtcNow -lt $deadline -and -not $runId) {
        if ($nextSleepSeconds -gt 0) { Start-Sleep -Seconds $nextSleepSeconds }
        if ([DateTime]::UtcNow -ge $deadline) { break }
        $list = Invoke-CloudGh -Arguments @('api', "repos/$Target/actions/runs?event=workflow_dispatch&per_page=100") -Token $Token
        if ($list.Code -eq 0) {
            $lastRateLimitNotice = ''
            $runId = Find-CloudRunId -Json ($list.Output -join '') -RunKey $RunKey
            if ($runId) { break }
            $nextSleepSeconds = 5
        } else {
            $rlStep = Test-CloudPollRateLimit -Result $list -DeadlineUtc $deadline -LastNoticeKey $lastRateLimitNotice -Token $Token
            if ($rlStep.Rejected) { throw [UnauthorizedAccessException]::new($rlStep.Message) }
            if ($rlStep.IsRateLimited) {
                $lastRateLimitNotice = $rlStep.NoticeKey
                $nextSleepSeconds = $rlStep.WaitSeconds
                continue
            }
            $nextSleepSeconds = 5
        }
        $minutes = [int][math]::Floor($clock.Elapsed.TotalMinutes)
        if ($minutes -gt $lastNote) {
            $lastNote = $minutes
            Write-Host '  waiting for a GitHub runner'
        }
    }
    return $runId
}

function Resolve-CloudSshHostName {
    <#
    Resolves an SSH host alias (such as `github-repo`) to its configured HostName, or returns
    $null when no HostName rule applies. Reads SshConfigPath (defaulting to ~/.ssh/config) with
    OpenSSH first-match-wins rules, and falls back to `ssh -G` when no explicit config path was
    given (covering Include directives and system ssh_config). Never connects to the network.
    #>
    param(
        [Parameter(Mandatory)] [string]$HostAlias,
        [string]$SshConfigPath = ''
    )
    $alias = $HostAlias.Trim()
    if ($alias -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]*$') { return $null }

    $explicitConfig = -not [string]::IsNullOrWhiteSpace($SshConfigPath)
    $configPath = $SshConfigPath
    if (-not $explicitConfig) {
        $homeDir = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
        if ($homeDir) { $configPath = Join-Path $homeDir '.ssh\config' }
    }

    if ($configPath -and (Test-Path -LiteralPath $configPath -PathType Leaf)) {
        $inMatchingHost = $false
        foreach ($rawLine in @(Get-Content -LiteralPath $configPath -ErrorAction SilentlyContinue)) {
            $line = ($rawLine -replace '#.*$', '').Trim()
            if (-not $line) { continue }
            $match = [regex]::Match($line, '^([A-Za-z][A-Za-z0-9]*)(?:\s*=\s*|\s+)(.+)$')
            if (-not $match.Success) { continue }
            $keyword = $match.Groups[1].Value.ToLowerInvariant()
            $value = $match.Groups[2].Value.Trim()
            if ($keyword -eq 'host') {
                $matched = $false
                $negated = $false
                foreach ($token in @($value -split '\s+' | Where-Object { $_ })) {
                    $pattern = $token.Trim('"')
                    if ($pattern.StartsWith('!')) {
                        if ($alias -ilike $pattern.Substring(1)) { $negated = $true }
                    } elseif ($alias -ilike $pattern) {
                        $matched = $true
                    }
                }
                $inMatchingHost = ($matched -and -not $negated)
            } elseif ($keyword -eq 'match') {
                $inMatchingHost = $false
            } elseif ($inMatchingHost -and $keyword -eq 'hostname') {
                $resolved = ($value -split '\s+')[0].Trim('"').ToLowerInvariant()
                if ($resolved) { return $resolved }
            }
        }
    }

    if (-not $explicitConfig -and (Get-Command ssh -ErrorAction SilentlyContinue)) {
        $sshOut = Invoke-CloudNative -FilePath 'ssh' -Arguments @('-G', '--', $alias) -TimeoutSeconds 15
        if ($sshOut.Code -eq 0) {
            foreach ($line in @($sshOut.Output)) {
                if ($line -match '^\s*hostname\s+(\S+)\s*$') {
                    $resolved = $Matches[1].ToLowerInvariant()
                    if ($resolved -ne $alias.ToLowerInvariant()) { return $resolved }
                    return $null
                }
            }
        }
    }
    return $null
}

function Resolve-CloudGitHubRepo {
    <#
    Extracts `owner/repo` from a GitHub git remote URL, or returns $null for non-GitHub remotes.
    Supports HTTPS (`https://github.com/owner/repo.git`), SSH (`git@github.com:owner/repo.git`,
    `ssh://git@ssh.github.com:443/owner/repo.git`), and SSH host aliases whose SSH config maps
    HostName to github.com or ssh.github.com (such as `github-repo:owner/repo.git`).
    #>
    param(
        [string]$RemoteUrl,
        [string]$SshConfigPath = ''
    )
    $url = if ($null -eq $RemoteUrl) { '' } else { $RemoteUrl.Trim() }
    if (-not $url) { return $null }

    $hostName = ''
    $repoPath = ''
    $isSsh = $false

    if ($url -match '^(https?|ssh|git)://(?:[^/@\s]+@)?([^/:\s]+)(?::\d+)?/(.+)$') {
        $scheme = $Matches[1].ToLowerInvariant()
        $hostName = $Matches[2].ToLowerInvariant()
        $repoPath = $Matches[3]
        $isSsh = ($scheme -eq 'ssh')
    } elseif ($url -notmatch '://' -and $url -notmatch '\\' -and $url -match '^(?:[^/@:\s]+@)?([A-Za-z0-9._-]{2,}):(.+)$') {
        $hostName = $Matches[1].ToLowerInvariant()
        $repoPath = $Matches[2]
        $isSsh = $true
    } else {
        return $null
    }

    $repoPath = $repoPath.TrimStart('/')
    $repoPath = $repoPath -replace '/+$', ''
    $repoPath = $repoPath -replace '\.git$', ''
    if ($hostName -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]*$') { return $null }
    if ($repoPath -notmatch '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$' -or $repoPath -match '(^|/)\.\.?(/|$)') {
        return $null
    }

    $githubHosts = @('github.com', 'ssh.github.com')
    if ($hostName -in $githubHosts) { return $repoPath }

    if ($isSsh) {
        $resolvedHost = Resolve-CloudSshHostName -HostAlias $hostName -SshConfigPath $SshConfigPath
        if ($resolvedHost -and ($resolvedHost -in $githubHosts)) { return $repoPath }
    }
    return $null
}

function Test-CloudOwnLoginReady {
    # True when this PC's own gh login (no runner token) is signed in, for read-only fallbacks.
    $own = Invoke-CloudGh -Arguments @('auth', 'status', '--hostname', 'github.com')
    return ($own.Code -eq 0)
}

function Resolve-CloudRepoContext {
    param([Parameter(Mandatory)] [string]$RepoRoot)

    $remote = Invoke-CloudGit $RepoRoot @('remote','get-url','origin')
    $repo = Resolve-CloudGitHubRepo -RemoteUrl ($remote.Output -join '')
    if (-not $repo) { throw 'origin is not a GitHub repository.' }

    $variable = Invoke-CloudGh @('variable','get','GAME_TEST_RUNNER','--repo',$repo)
    if ($variable.Code -ne 0) { throw "Cannot read GAME_TEST_RUNNER for $repo. $(Get-CloudResultErrorText $variable)" }
    $target = ($variable.Output -join '').Trim()
    if ($target -notmatch '^[a-zA-Z0-9._-]+/[a-zA-Z0-9._-]+$' -or $target -eq $repo) {
        throw "GAME_TEST_RUNNER for $repo does not name a separate runner repository."
    }

    $dir = Join-Path $env:LOCALAPPDATA 'Automatoes\game-checks'
    $token = "$env:AUTOMATOES_TEST_RUNNER_TOKEN".Trim()
    $tokenPath = Join-Path $dir 'runner-token.txt'
    if (-not $token -and (Test-Path -LiteralPath $tokenPath -PathType Leaf)) {
        $token = [IO.File]::ReadAllText($tokenPath).Trim()
    }
    Assert-PublicRunner -Target $target -Token $token
    return [pscustomobject]@{
        Repo = $repo; Target = $target; Token = $token
        Runner = [pscustomobject]@{
            Repo = $target; Source = $repo; Dir = $dir
            KeyPath = ''; Sha = ''; Commit = ''; RunKey = ''
        }
    }
}

function Assert-PublicRunner {
    param([string]$Target, [string]$Token)
    $result = Invoke-CloudGh -Arguments @('api',"repos/$Target",'--jq','.visibility') -Token $Token
    if ($result.Code -ne 0) {
        throw "Could not verify the visibility of $Target. No tests started. $(Get-CloudResultErrorText $result)"
    }
    if (($result.Output -join '').Trim() -cne 'public') {
        throw "GAME_TEST_RUNNER points to $Target, which is not public. No tests started."
    }
}

function Confirm-CloudGameRun {
    param([string]$RepoRoot, [string]$RunId, $Runner, [string]$Token)
    $target = $Runner.Repo
    $view = Invoke-CloudGh -Arguments @('api',"repos/$target/actions/runs/$RunId",
        '--jq','{event,path,head_branch,display_title}') -Token $Token
    if ($view.Code -ne 0) { throw "Cannot verify run $RunId. $(Get-CloudResultErrorText $view)" }
    $run = ($view.Output -join '') | ConvertFrom-Json
    if ($run.event -ne 'workflow_dispatch' -or $run.path -cne ".github/workflows/$script:CloudWorkflow" -or
        $run.head_branch -ne 'main' -or $run.display_title -cnotmatch "^check-$script:GameProject-([0-9a-f]{40})-[0-9a-f]{32}$") {
        throw "Run $RunId does not belong to the Simulator workflow on $target."
    }
    $sha = $Matches[1]
    $record = Read-TestStateFile (Get-CloudRunFile $target $RunId)
    if ($record) {
        if ($record.Sha -cne $sha -or $record.Key -cne $run.display_title -or $record.Repo -ne $Runner.Source) {
            throw "Run $RunId does not match the local dispatch record."
        }
    } else {
        $head = Invoke-CloudGit -RepoRoot $RepoRoot -Arguments @('rev-parse','HEAD')
        if ($head.Code -ne 0 -or ($head.Output -join '').Trim() -cne $sha) {
            throw "Run $RunId tested $sha and has no matching dispatch record for this checkout."
        }
    }
    $Runner.Sha = $sha
    $Runner.Commit = if ($record.Commit) { $record.Commit } else { $sha }
    $Runner.RunKey = $run.display_title
    $Runner.KeyPath = Join-Path $Runner.Dir "$($run.display_title).xml"
}

function Set-GameStatus {
    param($Runner, [string]$RunId, [ValidateSet('pending','failure','success')] [string]$State)
    $url = "https://github.com/$($Runner.Repo)/actions/runs/$RunId"
    $repo = $Runner.Source
    $sha = $Runner.Commit
    $status = Invoke-CloudGh -Arguments @('api','-X','POST',"repos/$repo/statuses/$sha",
        '-f',"state=$State",'-f','context=game-checks','-f',"target_url=$url",'--silent')
    if ($status.Code -ne 0) { throw "Could not report $State for $sha on $repo. Run: $url. $(Get-CloudResultErrorText $status)" }
}

function Remove-CloudTestBranch {
    param([string]$RepoRoot, [string]$Branch, [string]$Sha)
    $cleanup = Invoke-CloudGit -RepoRoot $RepoRoot -Arguments @('push','--quiet','--no-verify',
        "--force-with-lease=refs/heads/$($Branch):$Sha",'origin',":refs/heads/$Branch")
    if ($cleanup.Code -ne 0) {
        Write-Warning "Could not remove temporary branch $Branch at $Sha. $(Get-CloudResultErrorText $cleanup)"
        return $false
    }
    return $true
}

function Read-CloudFailureLog {
    param([string]$RunId, $Runner, [string]$Suite, [string]$Token, [hashtable]$LogOut = $null)

    if ($Suite -notin $script:TestSuites) { throw "Unexpected suite $Suite" }
    if (-not (Test-Path -LiteralPath $Runner.KeyPath -PathType Leaf)) {
        Write-Warning "Missing log key for run $RunId on this PC."
        if ($null -ne $LogOut) { $LogOut.Unavailable = $true }
        return
    }

    $dir = Join-Path ([IO.Path]::GetTempPath()) "automatoes-cloud-$RunId-$Suite-$([guid]::NewGuid().ToString('N'))"
    $download = Invoke-CloudGh -Token $Token -TimeoutSeconds 90 -Arguments @(
        'run','download',$RunId,'--repo',$Runner.Repo,'--name',"sealed-$Suite",'--dir',$dir)
    if ($download.Code -ne 0) {
        Write-Warning "No encrypted log for $Suite. $(Get-CloudResultErrorText $download)"
        if ($null -ne $LogOut) { $LogOut.Unavailable = $true }
        return
    }

    $path = Join-Path $dir 'test.log'
    try {
        Unprotect-TestFile -InFile (Join-Path $dir 'checks.sealed') -OutFile $path -PrivateKeyPath $Runner.KeyPath
        $text = [IO.File]::ReadAllText($path)
        [IO.File]::WriteAllText($path, $text, [Text.UTF8Encoding]::new($false))
        if ($null -ne $LogOut) {
            $LogOut.Path = $path
            $LogOut.Text = $text
            $LogOut.Unavailable = $false
        }
    } catch {
        Write-Warning "Could not read the $Suite log. $($_.Exception.Message)"
        if ($null -ne $LogOut) { $LogOut.Unavailable = $true }
        return
    }

    # Windows PowerShell, Luau and both Node test reporters put the failure before its context.
    # Lune names a file without its ending, such as tests\garden:24:, also in the trace below it.
    # luau-lsp default format reports file.luau(line,col): Kind: message.
    $lines = $text -split "`r?`n"
    $failure = '^\s*(?:not ok\s+|\u2716\s+|FAIL(?:\s|:)|AssertionError|error(?:\[.*?\])?:|.*\.luau:\d+:|.*\.luau\(\d+,\d+(?:-\d+(?:,\d+)?)?\):(?!\s*(?:Warning|Hint|Information)\b)|[A-Za-z]:\\\S+:\d+: (?!in function)|At .+\.ps1:\d+)'
    $hits = @($lines | Select-String -Pattern $failure -Context 1,3)
    Write-Host "Full $Suite log: $path"
    if ($hits.Count) {
        $summary = foreach ($hit in $hits) {
            $hit.Context.DisplayPreContext
            $hit.Line
            $hit.Context.DisplayPostContext
        }
        $summary | Select-Object -First 45 | ForEach-Object { Write-Host "  $_" }
        if (@($summary).Count -gt 45) { Write-Host "  Showing 45 lines of highlights. Full log: $path" }
        return @($hits | ForEach-Object { $_.Line.Trim() } | Select-Object -Unique)
    }
    $lines | Select-Object -Last 25 | ForEach-Object { Write-Host "  $_" }
}

function Get-CloudSuiteJobs {
    param($State)
    # The runner has a separate workflow-validation job that does not test the game.
    foreach ($job in $State.jobs) {
        if ($job.name -match '^checks \(([^)]+)\)$' -and $Matches[1] -in $script:TestSuites) { $job }
    }
}

function Show-CloudRunResult {
    param([string]$RunId, $State, $Runner, [string]$Token)
    $target = $Runner.Repo
    $jobs = @(Get-CloudSuiteJobs $State)
    $flaky = @(Get-CloudFlakyJobs -Target $target -RunId $RunId -State $State)
    try { Complete-TestPassWatch -Target $target -RunId $RunId -State $State -Runner $Runner -Token $Token }
    catch { Write-Warning "Could not record test predictions ($($_.Exception.Message))" }

    Write-Host "`n=== summary (GitHub, run $RunId) ===" -ForegroundColor Cyan
    Write-Host "Dispatched source commit: $($Runner.Commit)"
    $failed = 0
    $total = 0.0
    foreach ($suite in $script:TestSuites) {
        $job = @($jobs | Where-Object name -eq "checks ($suite)")
        $duration = ''
        if ($job.Count -ne 1 -or $job[0].status -ne 'completed') {
            $outcome = 'UNCONFIRMED'
        } else {
            $job = $job[0]
            $outcome = switch ($job.conclusion) {
                'success' { if ($job.name -in $flaky.Job) { 'FLAKY' } else { 'PASS' } }
                'cancelled' { 'CANCELLED' }
                'skipped' { 'SKIPPED' }
                default { 'FAIL' }
            }
            if ($job.startedAt -and $job.completedAt) {
                $seconds = ([DateTimeOffset]$job.completedAt - [DateTimeOffset]$job.startedAt).TotalSeconds
                $duration = '{0:F1}s' -f $seconds
                $total += $seconds
            }
        }
        Write-Host ('  {0,-11} {1} {2,8}' -f $suite, $outcome, $duration)
        if ($outcome -notin 'PASS','FLAKY') { $failed++ }
        if ($outcome -eq 'FAIL') { $null = Read-CloudFailureLog -RunId $RunId -Runner $Runner -Suite $suite -Token $Token }
    }
    Write-Host ('  {0,-11} {1,14:F1}s' -f 'total', $total)
    foreach ($item in $flaky) {
        Write-Host "  FLAKY $($item.Job): $($item.Tests -join ', ')" -ForegroundColor Yellow
    }
    Write-Host "Log: https://github.com/$target/actions/runs/$RunId"
    if ($State.conclusion -eq 'cancelled') { Write-Host 'RESULT: CANCELLED' -ForegroundColor Yellow; return 1 }
    if ($failed -or $State.conclusion -ne 'success') {
        Write-Host "RESULT: FAILED ($failed unconfirmed or failed suites, run $($State.conclusion))" -ForegroundColor Red
        return [math]::Max(1,$failed)
    }
    if ($flaky.Count) { Write-Host 'RESULT: FLAKY (failed initially, passed on retry)' -ForegroundColor Yellow }
    elseif ($State.attempt -gt 1) { Write-Host 'RESULT: PASSED ON RERUN (original failure details unavailable)' -ForegroundColor Yellow }
    else { Write-Host 'RESULT: PASSED' -ForegroundColor Green }
    return 0
}

function Complete-GameTestRun {
    param([string]$Target, [string]$RunId, $State, $Runner, [string]$RepoRoot, [string]$Token)
    $code = Show-CloudRunResult -RunId $RunId -State $State -Runner $Runner -Token $Token
    $file = Get-CloudRunFile $Target $RunId
    Invoke-TestStateLock -Name "retry-$RunId" -Body {
        $record = Read-TestStateFile $file
        if (-not $record -or $record.Key -cne $Runner.RunKey) { return }
        if ($record.Branch) {
            $branch = $script:CloudBranchPrefix + $Runner.RunKey
            if ($record.Branch -ceq $branch -and (Remove-CloudTestBranch -RepoRoot $RepoRoot -Branch $branch -Sha $Runner.Sha)) {
                $record.Branch = ''
                Write-TestStateFile $file ($record | ConvertTo-Json -Depth 8 -Compress)
            }
        }
        if ($record.Reported -ne $State.attempt) {
            $result = if ($code -eq 0) { 'success' } else { 'failure' }
            Set-GameStatus -Runner $Runner -RunId $RunId -State $result
            $record.Reported = $State.attempt
            Write-TestStateFile $file ($record | ConvertTo-Json -Depth 8 -Compress)
        }
    }
    return $code
}

function Get-CloudTestRunResult {
    param([string]$RepoRoot, [string]$RunId, [switch]$Wait, [double]$WaitMinutes = 9, $Context = $null)
    if (-not $Context) {
        $Context = Resolve-CloudRepoContext -RepoRoot $RepoRoot
        Confirm-CloudGameRun -RepoRoot $RepoRoot -RunId $RunId -Runner $Context.Runner -Token $Context.Token
    }
    $runner = $Context.Runner
    $target = $runner.Repo
    $readToken = $Context.Token
    $checkCommand = "powershell -ExecutionPolicy Bypass -File tools\test.ps1 -CheckRun $RunId"
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $deadline = [DateTime]::UtcNow.AddMinutes($WaitMinutes)
    $shownFailures = @{}
    $lastProgress = ''
    $lastRateLimitNotice = ''
    $pollFailures = 0

    do {
        $view = Get-CloudTestStatus -Target $target -RunId $RunId -Token $readToken
        if ($view.Code -ne 0) {
            $rate = Test-CloudPollRateLimit -Result $view -DeadlineUtc $deadline -LastNoticeKey $lastRateLimitNotice -Token $readToken
            if ($rate.Rejected) { throw $rate.Message }
            if ($rate.ResetUtc -and $readToken -and (Test-CloudOwnLoginReady)) {
                Write-Host "Reading public results with this PC's gh login." -ForegroundColor Yellow
                $readToken = ''
                continue
            }
            if ($Wait -and $rate.IsRateLimited -and $rate.WaitSeconds -gt 0) {
                $lastRateLimitNotice = $rate.NoticeKey
                Start-Sleep -Seconds $rate.WaitSeconds
                continue
            }
            $why = Get-CloudResultErrorText $view
            $pollFailures++
            if (-not $Wait -or $pollFailures -ge 10) { throw "Cannot read run $RunId ($why). $checkCommand" }
            Write-Warning "GitHub status unavailable ($why). Retrying."
            Start-Sleep -Seconds ([math]::Min(60,5*$pollFailures))
            continue
        }

        $pollFailures = 0
        $state = ($view.Output -join '') | ConvertFrom-Json
        if (-not $state.status) { throw "Missing status for run $RunId." }
        if ($state.status -eq 'completed') {
            if ($state.displayTitle -cne $runner.RunKey) { throw "Run $RunId has a different dispatch key." }
            if (-not (Request-CloudTestRetry -Target $target -RunId $RunId -State $state -Runner $runner -Token $Context.Token)) {
                return (Complete-GameTestRun -Target $target -RunId $RunId -State $state -Runner $runner `
                    -RepoRoot $RepoRoot -Token $readToken)
            }
            if (-not $Wait) { break }
            Start-Sleep -Seconds 10
            continue
        }

        $jobs = @(Get-CloudSuiteJobs $state)
        $progress = foreach ($job in $jobs) {
            $status = if ($job.status -eq 'completed') { $job.conclusion } else { $job.status }
            "$($job.name) $status"
        }
        $line = "Run $RunId $($state.status) $($progress -join ', ')"
        if ($lastProgress -ne $line) { Write-Host $line; $lastProgress = $line }
        foreach ($job in $jobs) {
            if ($job.conclusion -ne 'failure' -or $shownFailures[$job.name]) { continue }
            $suite = $job.name -replace '^checks \((.+)\)$','$1'
            $null = Read-CloudFailureLog -RunId $RunId -Runner $runner -Suite $suite -Token $readToken
            $shownFailures[$job.name] = $true
        }
        if (-not $Wait) { break }
        Start-Sleep -Seconds ([math]::Max(5, (Get-CloudPollIntervalSeconds -ElapsedSeconds $clock.Elapsed.TotalSeconds)))
    } while ([DateTime]::UtcNow -lt $deadline)

    Write-Host "Check again later: $checkCommand"
    return 2
}

function Get-CloudPollIntervalSeconds {
    <#
    Pure. Adaptive polling cadence for GitHub test runs so fast runs return within seconds of
    finishing while longer runs stay gentle on the GitHub REST API rate limit.
    #>
    param([double]$ElapsedSeconds = 0.0)

    if ($ElapsedSeconds -lt 90.0) { return 2 }
    if ($ElapsedSeconds -lt 180.0) { return 4 }
    if ($ElapsedSeconds -lt 300.0) { return 6 }
    return 10
}

function Invoke-CloudTestRun {
    <#
    Runs the tests on GitHub. Returns the exit code: the failed suite count, or 1 when GitHub cannot
    be used (nothing runs on this PC instead). With -NoWait, returns 0 right after dispatching and
    printing the RunId so short-command callers can check back with -CheckRun <id>.
    #>
    param(
        [Parameter(Mandatory)] [string]$RepoRoot,
        [Parameter(Mandatory)] [string]$TestArgs,
        # Both game suites must pass before this revision gets a successful status.
        [string[]]$Suites = @(),
        # Return immediately after dispatching and resolving the GitHub run ID.
        [switch]$NoWait,
        # Test the checkout as it is, without merging main into the tested files.
        [switch]$Alone
    )

    function Write-NoRun([string]$Why) {
        Write-Host "GitHub run not possible ($Why). Tests never run on this PC, so nothing ran." -ForegroundColor Red
    }

    Assert-CloudGitState -RepoRoot $RepoRoot
    $ctx = Resolve-CloudRepoContext -RepoRoot $RepoRoot
    $runner = $ctx.Runner
    $runnerToken = $ctx.Token
    $repo = $ctx.Repo
    $target = $ctx.Target

    $map = Get-CloudTestMap -RepoRoot $RepoRoot
    $source = New-CloudSourceCommit -RepoRoot $RepoRoot -Map $map.File -Alone:$Alone
    if (-not $source.Ok) { Write-NoRun $source.Detail; return 1 }

    $id = "check-$script:GameProject-$($source.Sha)-$([guid]::NewGuid().ToString('N'))"
    $runner.Sha = $source.Sha
    $runner.Commit = $source.Commit
    $runner.RunKey = $id
    $runner.KeyPath = Join-Path $runner.Dir "$id.xml"
    $public = New-TestSealKey -PrivateKeyPath $runner.KeyPath
    $branch = $script:CloudBranchPrefix + $id
    $what = if ($source.Snapshot) { 'snapshot of the work tree' } else { 'HEAD' }
    Write-Host "`n=== GitHub run: $what $($source.Commit.Substring(0, 7)), tools\test.ps1 $TestArgs ===" -ForegroundColor Cyan
    Write-Host $source.Note
    Write-Host $map.Note

    $push = Invoke-CloudGit -RepoRoot $RepoRoot -Arguments @('push', '--quiet', '--no-verify', 'origin', "$($source.Sha):refs/heads/$branch") -TimeoutSeconds 600
    if ($push.Code -ne 0) { Write-NoRun "push failed: $(Get-CloudResultErrorText -Result $push)"; return 1 }

    Write-Host "Runner repo: $target"
    $handedOff = $false
    $runId = $null
    $predictions = $null
    try {
        $predictions = New-TestPassWatch -RepoRoot $RepoRoot -Sha $source.Sha -TestArgs $TestArgs -Suites $Suites -Target $target -Token $runnerToken
    } catch { Write-Warning "Could not predict test reuse ($($_.Exception.Message)). All jobs will run." }
    try {
        $dispatchArgs = @('workflow', 'run', $script:CloudWorkflow, '--repo', $target, '--ref', 'main',
            '-f', "project=$script:GameProject", '-f', "revision=$($source.Sha)",
            '-f', "run_key=$id", '-f', "log_key=$public")
        $dispatch = Invoke-CloudGh -Arguments $dispatchArgs -Token $runnerToken
        if ($runnerToken -and (Test-CloudCredentialsRejected $dispatch)) { Write-NoRun 'GitHub refused the test runner token'; return 1 }
        if ($dispatch.Code -ne 0) { Write-NoRun "dispatch failed: $(Get-CloudResultErrorText -Result $dispatch)"; return 1 }

        try {
            $runId = Resolve-CloudRunId -Dispatch $dispatch -Target $target -RunKey $id -Token $runnerToken
        } catch [UnauthorizedAccessException] {
            $handedOff = $true
            Write-Host "$($_.Exception.Message). Dispatch accepted, look for $id in https://github.com/$target/actions" -ForegroundColor Red
            return 1
        }
        if (-not $runId) {
            Write-Host 'No GitHub runner picked the run up within 10 minutes; nothing ran on this PC either.' -ForegroundColor Red
            return 1
        }
        $url = "https://github.com/$target/actions/runs/$runId"
        Write-Host "Run: $url"
        Save-CloudDispatch -Target $target -RunId $runId -Key $id -Sha $source.Sha -Commit $source.Commit -Repo $repo `
            -TestArgs $TestArgs -Suites $Suites -Predictions $predictions
        try { Set-GameStatus -Runner $runner -RunId $runId -State pending }
        catch { Write-Warning $_.Exception.Message }

        if ($NoWait) {
            $handedOff = $true
            Write-Host "RunId: $runId"
            Write-Host "Branch: $branch"
            Write-Host "Check status: powershell -ExecutionPolicy Bypass -File tools\test.ps1 -CheckRun $runId"
            Write-Host "Wait for it: powershell -ExecutionPolicy Bypass -File tools\test.ps1 -CheckRun $runId -Wait"
            return 0
        }

        $code = Get-CloudTestRunResult -RepoRoot $RepoRoot -RunId $runId -Wait -WaitMinutes 150 -Context $ctx
        $handedOff = $true
        return $code
    } finally {
        # A run left going on purpose keeps its branch (queued jobs still fetch the commit); the
        # -CheckRun that sees it finish deletes the branch.
        if (-not $handedOff) {
            if ($runId) {
                # Interrupted here: stop the run too, so it does not keep a runner for nothing.
                $null = Invoke-CloudGh -Arguments @('run', 'cancel', $runId, '--repo', $target) -Token $runnerToken
            }
            $null = Remove-CloudTestBranch -RepoRoot $RepoRoot -Branch $branch -Sha $source.Sha
        }
    }
}
