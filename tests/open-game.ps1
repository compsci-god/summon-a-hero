$ErrorActionPreference='Stop'
if ($env:GITHUB_ACTIONS -ne 'true') { throw 'GitHub Actions only.' }
$dir=Join-Path $env:RUNNER_TEMP 'Preview source'
$sibling=Join-Path $env:RUNNER_TEMP 'Preview sibling'
git init -b feature $dir
Push-Location $dir
try {
    $null=New-Item -ItemType Directory tools
    foreach ($name in 'native','test','open-game','serve') {
        Copy-Item "$PSScriptRoot\..\tools\$name.ps1" tools
    }
    # The real one needs Studio or a saved map. tests/map.luau covers how the two places are joined.
    @'
import {copyFileSync,appendFileSync} from "node:fs";
const [action,code,out]=process.argv.slice(2);
if(action!=="add") throw Error("Unexpected "+action);
copyFileSync(code,out);
appendFileSync(out,"with map\n");
console.log(JSON.stringify({from:"the copy on this PC",saved:"2026-01-02T03:04:05.000Z"}));
'@ | Set-Content tools/map.mjs -Encoding Ascii
    'first source' | Set-Content default.project.json
    git add tools default.project.json
    git -c user.name=CI -c user.email=ci@example.org commit -m Initial
    $head=git rev-parse HEAD
    git remote add origin $dir
    git branch main
    git worktree add --detach $sibling HEAD
    function rojo {
        if ($args[0] -ne 'build' -or $args[2] -ne '-o') {throw "Unexpected Rojo arguments $args"}
        Copy-Item -LiteralPath $args[1] -Destination $args[3]
        $global:LASTEXITCODE=0
    }
    'unfinished' | Set-Content "$sibling\default.project.json"
    'different' | Set-Content content.txt
    $preview=& .\tools\open-game.ps1 -Source local -Worktree $sibling -Prepare | ConvertFrom-Json
    function Read-Code($File) {
        $lines=@(Get-Content $File)
        if ($lines.Count -ne 2 -or $lines[1] -ne 'with map') {throw "No map in $File"}
        return $lines[0]
    }
    if ((Read-Code $preview.file) -ne 'unfinished' -or $preview.state -ne 'prepared') {throw 'Wrong local copy.'}
    if ($preview.map.from -ne 'the copy on this PC' -or !$preview.map.saved) {throw 'The preview hides the age of its map.'}

    # Fake the service only. Each revision exists only on the remote, while a different, dirty checkout is open.
    $remote=Join-Path $env:RUNNER_TEMP 'Preview remote'
    git clone --quiet --no-local $dir $remote
    'throw "Remote build scripts must not execute"' | Set-Content "$remote\tools\check.ps1"
    function Save-Revision($Branch) {
        "$Branch source" | Set-Content "$remote\default.project.json"
        git -C $remote add default.project.json tools/check.ps1
        $null=git -C $remote -c user.name=CI -c user.email=ci@example.org commit -m $Branch
        git -C $remote branch -f $Branch HEAD
        return (git -C $remote rev-parse HEAD)
    }
    $commitSha=Save-Revision older
    $prSha=Save-Revision review
    $mainSha=Save-Revision main
    git remote set-url origin $remote
    'local source' | Set-Content default.project.json
    $withPr=$true
    function gh {
        $global:LASTEXITCODE=0
        $cmd=$args -join ' '
        if ($cmd -like 'repo view *') {return 'owner/game'}
        if ($cmd -like 'api *pulls?state=*') {
            if (!$withPr) {return '[]'}
            return '[{"number":7,"head":{"sha":"'+$prSha+'"}}]'
        }
        if ($cmd -like 'api */pulls/7 *') {return $prSha}
        if ($cmd -like 'api */commits/bbbbbbb *') {return $commitSha}
        throw "Unexpected gh arguments $cmd"
    }
    function Assert-Preview($Expected,$Text,$Label,$Options) {
        $preview=& .\tools\open-game.ps1 @Options -Prepare | ConvertFrom-Json
        if ($preview.source -ne $Label -or $preview.commit -ne $Expected -or
            (Read-Code $preview.file) -ne $Text) {throw "Wrong preview for $Label"}
        if (Get-ChildItem .cache\studio -Directory -Recurse -Filter source) {throw 'Snapshot leaked.'}
    }
    Assert-Preview $prSha 'review source' 'PR 7' @{}
    Assert-Preview $prSha 'review source' 'PR 7' @{Pr=7}
    Assert-Preview $commitSha 'older source' Commit @{Commit='bbbbbbb'}
    Assert-Preview $mainSha 'main source' Main @{Source='Main'}
    Assert-Preview $head 'first source' Commit @{Source='Commit'}
    $withPr=$false
    Assert-Preview $head 'first source' Commit @{}
    # The name of the file says which version it is, because Studio shows it in its title.
    foreach ($case in @{name='^PR 7';options=@{Pr=7}},@{name='^Main';options=@{Source='Main'}}) {
        $options=$case.options
        $preview=& .\tools\open-game.ps1 @options -Prepare | ConvertFrom-Json
        if ((Split-Path $preview.file) -ne (Join-Path $env:USERPROFILE 'Previews') -or
            (Split-Path -Leaf $preview.file) -notmatch $case.name) {
            throw "Studio's title would hide the version in $($preview.file)"
        }
    }
    if ((Get-Content default.project.json) -ne 'local source') {throw 'Uncommitted edits changed.'}
    if ((git rev-parse HEAD) -ne $head -or (Get-Content content.txt) -ne 'different') {throw 'Checkout changed.'}

    function rojo {
        if ($args[0] -ne 'serve' -or $args[2] -ne '--address' -or $args[3] -ne '127.0.0.1') {
            throw "Unexpected Rojo arguments $args"
        }
        $global:LASTEXITCODE=0
        return $args[1]
    }
    if ((& .\tools\serve.ps1) -ne 'default.project.json') {throw 'Live sync must serve code-only default.project.json.'}
    $printed=(& .\tools\serve.ps1 -Prepare -Json | ConvertFrom-Json).address
    if ($printed -ne 'localhost') {throw "The Rojo plugin in Studio refuses the printed address $printed."}
} finally { Pop-Location }

# Offline pc-busy -IgnorePid checks: ignore only the caller's own window/process PIDs.
. "$PSScriptRoot\..\tools\pc-busy.ps1" -LoadOnly
$ownStudio=[pscustomobject]@{
    ForegroundProcess='RobloxStudioBeta'
    ForegroundPid=12345
    ForegroundTitle='Preview.rbxl - Roblox Studio'
    IsFullscreen=$false
    ActiveMicApps=@()
    RunningGameProcesses=@()
    RobloxSessions=@()
}
$normalBusy=Test-PcBusySnapshot -Snapshot $ownStudio
if (!$normalBusy.Busy -or $normalBusy.ForegroundPid -ne 12345 -or $normalBusy.Reasons -notcontains 'game') {
    throw 'Expected RobloxStudioBeta foreground to be busy without -IgnorePid.'
}
$ignoredFree=Test-PcBusySnapshot -Snapshot $ownStudio -IgnorePid @(12345)
if ($ignoredFree.Busy -or $ignoredFree.ForegroundPid -ne 12345 -or $ignoredFree.IgnoredPids -notcontains 12345) {
    throw 'Expected RobloxStudioBeta foreground to be free when its PID is ignored.'
}
$otherStudio=[pscustomobject]@{
    ForegroundProcess='RobloxStudioBeta'
    ForegroundPid=99999
    ForegroundTitle='Other.rbxl - Roblox Studio'
    IsFullscreen=$false
    ActiveMicApps=@()
    RunningGameProcesses=@()
    RobloxSessions=@()
}
$otherBusy=Test-PcBusySnapshot -Snapshot $otherStudio -IgnorePid @(12345)
if (!$otherBusy.Busy -or $otherBusy.ForegroundPid -ne 99999 -or $otherBusy.Reasons -notcontains 'game') {
    throw 'Expected a different RobloxStudioBeta PID to remain busy when another PID is ignored.'
}
$ignoredWithMic=[pscustomobject]@{
    ForegroundProcess='RobloxStudioBeta'
    ForegroundPid=12345
    ForegroundTitle='Preview.rbxl - Roblox Studio'
    IsFullscreen=$false
    ActiveMicApps=@('WisprFlow')
    RunningGameProcesses=@()
    RobloxSessions=@()
}
$micBusy=Test-PcBusySnapshot -Snapshot $ignoredWithMic -IgnorePid @(12345)
if (!$micBusy.Busy -or $micBusy.Reasons -notcontains 'dictation' -or $micBusy.Reasons -contains 'game') {
    throw 'Expected dictation to remain busy even when the foreground PID is ignored.'
}
$checkedFree=Invoke-PcBusyCheck -IgnorePid @(12345) -SnapshotProvider { $ownStudio }
if ($checkedFree.Busy -or $checkedFree.ForegroundPid -ne 12345 -or $checkedFree.IgnoredPids -notcontains 12345) {
    throw 'Expected Invoke-PcBusyCheck to forward -IgnorePid and return ForegroundPid/IgnoredPids.'
}
$mySession=(Get-Process -Id $PID).SessionId
$fakeProcesses=@(
    [pscustomobject]@{ Id=12345; ProcessName='RobloxStudioBeta'; SessionId=$mySession },
    [pscustomobject]@{ Id=99999; ProcessName='cs2'; SessionId=$mySession }
)
$runningAll=@(Get-PcBusyRunningGameProcesses -Processes $fakeProcesses)
if ($runningAll -notcontains 'RobloxStudioBeta' -or $runningAll -notcontains 'cs2') {
    throw 'Expected both fake game processes when -IgnorePid is omitted.'
}
$runningFiltered=@(Get-PcBusyRunningGameProcesses -Processes $fakeProcesses -IgnorePid @(12345))
if ($runningFiltered -contains 'RobloxStudioBeta' -or $runningFiltered -notcontains 'cs2') {
    throw 'Expected -IgnorePid to exclude only the matching process from running game processes.'
}
