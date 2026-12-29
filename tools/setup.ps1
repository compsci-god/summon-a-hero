<#
.SYNOPSIS
One-time setup for a new Windows PC: installs the pinned Roblox tools and the Rojo Studio plugin,
then lists what this PC still needs and how to get it. Run it again until nothing is missing.

.DESCRIPTION
The exit code is the number of missing required pieces. -Json prints the results for agents.
Use -Inspect for a read-only inventory. GitHub publishing rights, the shared test
runner and optional modeling tools are separate from local preview readiness.
#>
[CmdletBinding()]
param([switch]$Json, [switch]$Inspect)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'native.ps1')
$env:PATH = "$env:USERPROFILE\.rokit\bin;$env:PATH"
$results = [Collections.Generic.List[object]]::new()

function Add-Result([string]$Name, [bool]$Ok, [string]$Fix, [switch]$Optional) {
    $results.Add([PSCustomObject]@{ name = $Name; ok = $Ok; required = !$Optional; fix = if ($Ok) { '' } else { $Fix } })
}
function Test-Command([string]$Name) { [bool](Get-Command $Name -ErrorAction SilentlyContinue) }

$git=Test-Command git
Add-Result 'Git' $git 'winget install Git.Git'
if ($git) {
    $null=Invoke-Native git @('-C',$root,'var','GIT_AUTHOR_IDENT')
    Add-Result 'Commit identity' ($LASTEXITCODE -eq 0) 'Git needs a name and email before the first commit.' -Optional
}
$node=Test-Command node
if ($node) {
    $version=Invoke-Native node @('--version')
    $node=$LASTEXITCODE -eq 0 -and "$version" -match '^v(\d+)\.' -and [int]$Matches[1] -ge 18
}
Add-Result 'Node.js 18+' $node 'winget install OpenJS.NodeJS.LTS'
$gh = Test-Command gh
Add-Result 'GitHub CLI' $gh 'winget install GitHub.cli'
if ($gh) {
    $null = Invoke-Native gh @('api','user','--silent')
    $signedIn=$LASTEXITCODE -eq 0
    Add-Result 'GitHub sign-in' $signedIn 'Check your connection or sign in with gh auth login.'
    if ($signedIn) {
        $repo='kimberlite22/automatoes-simulator'
        $access=Invoke-Native gh @('repo','view',$repo,'--json','viewerPermission','--jq','.viewerPermission')
        $read=$LASTEXITCODE -eq 0 -and $access -in 'READ','TRIAGE','WRITE','MAINTAIN','ADMIN'
        Add-Result 'Simulator access' $read 'Check the signed-in GitHub account and the invitation to Automatoes Simulator.'
        if ($read) {
            Add-Result 'Push game branches' ($access -in 'WRITE','MAINTAIN','ADMIN') 'This account has read access only. Local previews still work.' -Optional
            $runner=Invoke-Native gh @('variable','get','GAME_TEST_RUNNER','--repo',$repo)
            if ($LASTEXITCODE -eq 0 -and $runner) {
                $push=Invoke-Native gh @('api',"repos/$runner",'--jq','.permissions.push')
                Add-Result 'Runner write access' ($LASTEXITCODE -eq 0 -and $push -eq 'true') 'Local previews work. An authorized teammate can start GitHub checks for your pushed commit.' -Optional
            } else {
                Add-Result 'Shared test runner' $false 'Runner configuration unavailable to this account. Local previews still work.' -Optional
            }
        }
    }
}

$rokit = Test-Command rokit
Add-Result 'Rokit' $rokit 'Download rokit from github.com/rojo-rbx/rokit/releases and run: rokit self-install'
if ($rokit) {
    # rokit.toml pins every version, the same list GitHub installs for its checks.
    if (!$Inspect) {
        Push-Location $root
        try { $null=Invoke-Native rokit @('install', '--no-trust-check') } finally { Pop-Location }
        Add-Result 'Pinned Roblox tools' ($LASTEXITCODE -eq 0) "rokit install failed: $script:NativeStderr"
    }
    foreach ($tool in 'rojo', 'selene', 'stylua', 'lune', 'luau-lsp') {
        Add-Result $tool (Test-Command $tool) 'Setup.cmd installs the pinned project tools.'
    }
}

. "$PSScriptRoot\studio-path.ps1"
$studio = [bool](Find-GameStudio)
Add-Result 'Roblox Studio' $studio 'Install Roblox Studio from create.roblox.com and sign in once'
if ($Inspect) {
    $installed=Test-Path -LiteralPath "$env:LOCALAPPDATA\Roblox\Plugins\RojoManagedPlugin.rbxm"
    Add-Result 'Rojo Studio plugin' $installed 'Setup.cmd installs the Rojo plugin for live sync.' -Optional
} elseif ($studio -and (Test-Command rojo)) {
    Push-Location $root
    try { $null=Invoke-Native rojo @('plugin', 'install') } finally { Pop-Location }
    Add-Result 'Rojo Studio plugin' ($LASTEXITCODE -eq 0) "rojo plugin install failed: $script:NativeStderr" -Optional
}
# Same lookup as tools\studio-mcp.cmd, which .mcp.json starts.
$mcp = (Test-Path -LiteralPath "$env:LOCALAPPDATA\Roblox\mcp.bat") -or
    [bool](Get-ChildItem "$env:LOCALAPPDATA\Roblox\Versions\*\StudioMCP.exe" -ErrorAction SilentlyContinue)
Add-Result 'Studio MCP executable' $mcp 'Install or update Roblox Studio'
if ($Inspect -and $node -and $mcp -and (Test-Path -LiteralPath "$root\tools\studio-bridge.mjs")) {
    Push-Location $root
    try {
        $probe="import {connect} from './tools/studio-bridge.mjs'; const b=await connect(); try {console.log((await b.studios()).length)} finally {b.close()}"
        $count=Invoke-Native node @('--input-type=module','-e',$probe)
        if ($LASTEXITCODE) {
            Add-Result 'Studio connection' $false "Could not reach Studio MCP. $script:NativeStderr" -Optional
        } else {
            Add-Result 'Studio connection' ([int]$count -gt 0) 'No connected editor. Open a place and check the Studio MCP setting in Assistant.' -Optional
        }
    } finally {Pop-Location}
}

$blender = [bool](Get-ChildItem 'C:\Program Files\Blender Foundation\Blender*\blender.exe' -ErrorAction SilentlyContinue)
Add-Result 'Blender (models)' $blender 'winget install BlenderFoundation.Blender' -Optional
Add-Result 'uv (Blender MCP)' (Test-Command uvx) 'winget install astral-sh.uv' -Optional

if ($Json) {
    ConvertTo-Json -InputObject @($results) -Compress
} else {
    foreach ($row in $results) {
        $state = if ($row.ok) { 'ok' } elseif ($row.required) { 'missing' } else { 'optional' }
        Write-Host ('{0,-9} {1,-20} {2}' -f $state, $row.name, $row.fix)
    }
}
exit @($results | Where-Object { !$_.ok -and $_.required }).Count
