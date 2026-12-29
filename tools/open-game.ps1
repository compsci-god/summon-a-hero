<#
Open or reuse a Studio copy of the current branch's PR or, without one, HEAD.
-Source Local includes this worktree's edits. -Source Main, -Pr 123 and
-Commit abc1234 build exactly that saved revision.
-Prepare leaves Studio closed.
Git holds only code, so the map comes from tools\map.mjs: from an open Studio window of the shared
place, otherwise from the copy on this PC. The result says which one and when it was saved.
#>
[CmdletBinding()]
param(
    [ValidateSet('Auto','Main','Local','Pr','Commit')][string]$Source='Auto',
    [ValidateRange(1,2147483647)][int]$Pr,
    [ValidatePattern('^[0-9a-f]{7,40}$')][string]$Commit,
    [string]$Worktree, [switch]$Prepare, [switch]$AllowBusy,
    [int[]]$IgnorePid=@(),
    [ValidateSet('Local','Cloud')][string]$StudioArt
)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\native.ps1"
$root=Split-Path -Parent $PSScriptRoot
$env:PATH="$env:USERPROFILE\.rokit\bin;$env:PATH"

function Read-GameCommand([string]$Program,[string[]]$Arguments) {
    $result=Invoke-Native $Program $Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Program failed. $script:NativeStderr" }
    return ($result -join "`n").Trim()
}

function Resolve-GameVersion {
    if ($Pr -and ($Commit -or $Source -notin 'Auto','Pr')) { throw 'Choose only one PR, commit, main or local version.' }
    if ($Commit -and $Source -notin 'Auto','Commit') { throw 'Choose only one commit, PR, main or local version.' }
    if ($Source -eq 'Local') { return @{label='Local';sha=(Read-GameCommand git @('rev-parse','HEAD'))} }
    if ($Source -eq 'Main') {
        $ref=Read-GameCommand git @('ls-remote','--exit-code','origin','refs/heads/main')
        return @{label='Main';sha=($ref -split '\s+')[0]}
    }
    if ($Commit) {
        $sha=Read-GameCommand gh @('api',"repos/{owner}/{repo}/commits/$Commit",'--jq','.sha')
        return @{label='Commit';sha=$sha}
    }
    if ($Pr) {
        $sha=Read-GameCommand gh @('api',"repos/{owner}/{repo}/pulls/$Pr",'--jq','.head.sha')
        $name=Read-GameCommand gh @('api',"repos/{owner}/{repo}/pulls/$Pr",'--jq','.title')
        return @{label="PR $Pr";sha=$sha;name=$name}
    }
    if ($Source -ne 'Commit') {
        $branch=Read-GameCommand git @('branch','--show-current')
        if ($branch) {
            $repo=Read-GameCommand gh @('repo','view','--json','nameWithOwner','--jq','.nameWithOwner')
            $head=[uri]::EscapeDataString(($repo -split '/')[0]+':'+$branch)
            $items=Read-GameCommand gh @('api',"repos/$repo/pulls?state=open&head=$head") | ConvertFrom-Json
            if (@($items).Count -gt 1) { throw 'Several open PRs use this branch. Specify a PR number.' }
            if ($items) { return @{label="PR $($items.number)";sha=$items.head.sha;name=$items.title} }
        }
        if ($Source -eq 'Pr') { throw 'No open PR for this branch. Specify a PR number or use local.' }
    }
    return @{label='Commit';sha=(Read-GameCommand git @('rev-parse','HEAD'))}
}

function Get-Revision([string]$Revision) {
    $null=Invoke-Native git @('cat-file','-e',"$Revision^{commit}")
    if ($LASTEXITCODE) {
        $null=Read-GameCommand git @('fetch','--no-tags','--no-write-fetch-head','origin',$Revision)
    }
}

function Read-Preview([string[]]$Params) {
    $result=node "$PSScriptRoot\preview.mjs" @Params
    if ($LASTEXITCODE -ne 0 -or !$result) {throw 'Could not query the Studio preview. Check Node.js and the Studio MCP connection.'}
    return ($result | ConvertFrom-Json)
}

# Rojo reads the saved project as data. The revision's scripts do not run on the host.
function New-RevisionPreview([string]$Revision,[string]$Id) {
    Get-Revision $Revision
    $resolved=Read-GameCommand git @('rev-parse','--verify',"$Revision^{commit}")
    if ($resolved -ne $Revision) {throw "Could not resolve the exact commit $Revision."}
    $dir=(New-Item -ItemType Directory -Path (Join-Path $root ".cache\studio\$Id")).FullName
    $archive=Join-Path $dir 'source.zip'
    $snapshot=Join-Path $dir 'source'
    $place=Join-Path $dir 'revision.rbxl'
    try {
        $null=Read-GameCommand git @('archive','--format=zip','-o',$archive,$Revision)
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [IO.Compression.ZipFile]::ExtractToDirectory($archive,$snapshot)
        $project=Join-Path $snapshot 'default.project.json'
        if (!(Test-Path -LiteralPath $project -PathType Leaf)) {throw "No default.project.json in $Revision."}
        $null=Read-GameCommand rojo @('build',$project,'-o',$place)
        return [pscustomobject]@{
            place=$place
            sha256=(Get-FileHash -LiteralPath $place).Hash
        }
    } finally {
        if (Test-Path -LiteralPath $archive) {Remove-Item -LiteralPath $archive -Force}
        if (Test-Path -LiteralPath $snapshot) {
            $resolvedSource=(Resolve-Path -LiteralPath $snapshot).ProviderPath
            if ($resolvedSource -ne (Join-Path $dir 'source')) { throw "Preview cleanup skipped unexpected folder $resolvedSource." }
            Remove-Item -LiteralPath $resolvedSource -Force -Recurse
        }
    }
}

$mutex=$null
$held=$false
Push-Location $root
try {
    if ($Worktree) {
        if ($Source -ne 'Local') { throw 'Worktree applies only to local files.' }
        $requested=(Resolve-Path -LiteralPath $Worktree).ProviderPath
        $trees=Read-GameCommand git @('worktree','list','--porcelain','-z')
        $paths=$trees.Split([char]0) | Where-Object { $_.StartsWith('worktree ') } |
            ForEach-Object { [IO.Path]::GetFullPath($_.Substring(9)) }
        if ($requested -notin $paths) { throw 'Expected a worktree of this repository.' }
        $root=$requested
        Set-Location -LiteralPath $root
    }
    $version=Resolve-GameVersion
    $sha=$version.sha
    if ($sha -notmatch '^[a-f0-9]{40}$') { throw 'Could not resolve a single commit.' }
    if (!$StudioArt) {
        $preference=git config --local --get automatoes.studioArt
        $StudioArt=if ($preference) { $preference } else { 'Cloud' }
    }
    $localArt=$StudioArt -eq 'Local'
    if (!$Prepare) {
        $key=$sha
        $name=($root -replace '[^a-zA-Z0-9]','_')
        $mutex=[Threading.Mutex]::new($false,"GamePreview_$name")
        try { $held=$mutex.WaitOne() } catch [Threading.AbandonedMutexException] { $held=$true }
        if ($version.label -eq 'Local') {
            $key=Read-Preview @('fingerprint')
            if ($key -isnot [string]) { throw $key.reason }
        }
        # Copies opened before previews had the map do not count as the same preview.
        $key+=':map'
        if ($localArt) { $key+=':local-art' }
        $existing=Read-Preview @('reuse',$version.label,$sha,$key)
        if ($existing) {
            $existing | ConvertTo-Json -Compress
            return
        }
    }
    $id=[guid]::NewGuid().ToString('N')
    if ($version.label -eq 'Local') {
        # Only builds. tools\check.ps1 covers format, lint and types before a push.
        $dir=(New-Item -ItemType Directory -Force -Path (Join-Path $root ".cache\studio\$id")).FullName
        $original=Join-Path $dir 'local.rbxl'
        $null=Read-GameCommand rojo @('build',(Join-Path $root 'default.project.json'),'-o',$original)
        $hash=(Get-FileHash -LiteralPath $original).Hash
    } else {
        $built=New-RevisionPreview $sha $id
        $original=$built.place
        $dir=Split-Path -Parent $original
        $hash=$built.sha256
    }
    # Studio's window title is the whole path, so a short folder keeps the PR's name in view.
    $name="$($version.name)" -replace '[^\w .,()-]',''
    if ($name.Length -gt 60) { $name=$name.Substring(0,60).Trim() }
    $title=(@($version.label,$name) | Where-Object { $_ }) -join ', '
    $shelf=(New-Item -ItemType Directory -Force -Path (Join-Path $env:USERPROFILE 'Previews')).FullName
    $file=Join-Path $shelf ("{0} {1} {2}.rbxl" -f $title,$sha.Substring(0,7),$id.Substring(0,6))
    [IO.File]::Copy($original,$file,$false)
    if ((Get-FileHash -LiteralPath $file).Hash -ne $hash) { throw 'Preview changed while copying.' }
    $map=Read-GameCommand node @("$PSScriptRoot\map.mjs",'add',$original,$file) | ConvertFrom-Json
    $hash=(Get-FileHash -LiteralPath $file).Hash
    $report=[ordered]@{source=$version.label;commit=$sha;worktree=$root;file=$file;state='prepared';map=$map}
    if ($localArt) {
        . "$PSScriptRoot\studio-path.ps1"
        $exe=Find-GameStudio
        if (!$exe) { throw "Local art needs Roblox Studio. The original place is at $file" }
        $revision=if ($Source -eq 'Local') { 'local' } else { $sha }
        if ($revision -ne 'local') {
            $null=Invoke-Native git @('cat-file','-e',"$sha^{commit}")
            if ($LASTEXITCODE) { $null=Read-GameCommand git @('fetch','--no-tags','--no-write-fetch-head','origin',$sha) }
        }
        $target=Join-Path $shelf ((Split-Path -Leaf $file) -replace '\.rbxl$',' local art.rbxl')
        try {
            $art=Read-GameCommand node @("$PSScriptRoot\studio-art.mjs",$revision,$exe,$file,$target) | ConvertFrom-Json
        } catch {
            throw "Local art failed. Use -StudioArt Cloud for the original place at $file. $_"
        }
        $report.cloudFile=$file
        $report.localArt=$art
        $report.art='Studio only, local meshes and color textures. Use -StudioArt Cloud for full Roblox materials or publishing.'
        $file=$target
        $report.file=$file
        $hash=(Get-FileHash -LiteralPath $file).Hash
    }
    if (!$Prepare) {
        $ignorePids=@($IgnorePid | Where-Object { $_ -gt 0 })
        $guard='C:\Dev\Kimberlites-Macro-Menu\tools\pc-busy.ps1'
        if (!(Test-Path -LiteralPath $guard)) { $guard="$PSScriptRoot\pc-busy.ps1" }
        $guardParams=@{ Json=$true }
        if ($ignorePids.Count -gt 0) {
            $guardCmd=Get-Command $guard -ErrorAction SilentlyContinue
            if (!$guardCmd -or !$guardCmd.Parameters.ContainsKey('IgnorePid')) {
                $guard="$PSScriptRoot\pc-busy.ps1"
            }
            $guardParams.IgnorePid=$ignorePids
        }
        # A running Roblox only matters for new Remote Desktop connections, not for one more window.
        foreach ($wait in 0,5) {
            $guardParams.WaitSeconds=$wait
            $desktop=& $guard @guardParams | ConvertFrom-Json
            if ($null -eq $desktop.Busy) { throw "Cannot determine desktop state. Preview saved to $file" }
            $busy=@($desktop.Reasons | Where-Object { $_ -ne 'roblox-running' }).Count -gt 0
            if (!$busy) { break }
        }
        if ($busy -and !$AllowBusy) {
            $report.reason="$($desktop.Detail) Studio stayed closed. Open the file when free or use -AllowBusy for an intentional interruption."
        } else {
            . "$PSScriptRoot\studio-path.ps1"
            $exe=Find-GameStudio
            if (!$exe) { throw "Roblox Studio was not found. The preview is ready at $file" }
            $process=Start-Process -FilePath $exe -ArgumentList ('"'+$file+'"') -PassThru
            # Windows PowerShell drops empty arguments, which would shift the ones after it.
            $mapSaved=if ($map.saved) { "$($map.saved)" } else { 'own' }
            $params=@('wait',$version.label,$sha,$key,$file,$hash,$mapSaved)
            $observed=Read-Preview $params
            foreach ($field in $observed.PSObject.Properties) { $report[$field.Name]=$field.Value }
            $report.launcherPid=$process.Id
        }
    }
    $report | ConvertTo-Json -Compress
} finally {
    if ($held) { $mutex.ReleaseMutex() }
    if ($mutex) { $mutex.Dispose() }
    Pop-Location
}
