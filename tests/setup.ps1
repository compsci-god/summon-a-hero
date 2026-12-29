$ErrorActionPreference='Stop'
if ($env:GITHUB_ACTIONS -ne 'true') {throw 'GitHub Actions only.'}

$base=Join-Path $env:RUNNER_TEMP 'Simulator onboarding'
$package=Join-Path $base 'Starter'
$checkoutPath=Join-Path $base 'Developer folder\game'
$archive=Join-Path $env:RUNNER_TEMP 'Starter.zip'
git archive --format=zip -o $archive HEAD Setup.cmd tools/start.ps1 tools/studio-path.ps1
if ($LASTEXITCODE) {throw 'Cannot package starter.'}
Expand-Archive -LiteralPath $archive -DestinationPath $package
if (!(Test-Path "$package\Setup.cmd")) {throw 'Missing Windows entry point.'}
. "$package\tools\start.ps1" -Destination $checkoutPath

# The fixture runs in a dedicated process. Nested setup scripts have their
# own script scope, but the simulated account and install state span the process.
$global:accept='n'
$global:signedIn=$false
$global:role='WRITE'
$global:access=$false
$global:dispatch='false'
$global:clones=0
$global:installs=0
$global:t3Runs=0
$env:T3CODE_HOME=Join-Path $base 'Local T3'
function Read-Host {return $global:accept}
function Find-GameStudio {return 'studio.exe'}
function Install-GamePackage {throw 'Unexpected Windows installation'}
function Install-GameRokit {throw 'Unexpected Rokit installation'}
function node {
    $global:LASTEXITCODE=0
    if ($args[0] -eq '--version') {return 'v22.1.0'}
    if ($args[0] -ne "$checkoutPath\tools\t3-setup.mjs" -or $args[1] -ne '--apply') {
        throw "Unexpected Node invocation $args"
    }
    $global:t3Runs++
}
function rokit { $global:LASTEXITCODE=0; $global:installs++; return 'installer output' }
function rojo { $global:LASTEXITCODE=0; $global:installs++; return 'plugin output' }
function selene {}
function stylua {}
function lune {}
function luau-lsp {}
function gh {
    $global:LASTEXITCODE=0
    switch -Wildcard ($args -join ' ') {
        'api user *' {if (!$global:signedIn) { $global:LASTEXITCODE=1 }; return}
        'auth login *' {$global:signedIn=$true; return}
        'repo view *' {if (!$global:access) {$global:LASTEXITCODE=1;return}; return $global:role}
        'repo clone *' {
            $global:clones++
            $dest=$args[-1]
            git init -q -b main $dest
            git -C $dest remote add origin https://github.com/kimberlite22/automatoes-simulator.git
            $null=New-Item -ItemType Directory "$dest\tools"
            foreach ($tool in 'setup.ps1','native.ps1','t3-setup.mjs','t3-client.mjs') {
                Copy-Item "$PSScriptRoot\..\tools\$tool" "$dest\tools"
            }
            Set-Content "$dest\tools\studio-path.ps1" 'function Find-GameStudio {return "studio.exe"}'
            Set-Content "$dest\tools\open-game.ps1" @'
param($Source,[switch]$Prepare)
if ($Source -ne 'Local' -or !$Prepare) {throw 'Opened a visible window.'}
$global:prepared+=1
@{file=$PSCommandPath} | ConvertTo-Json -Compress
'@
            return
        }
        'variable get GAME_TEST_RUNNER *' {return 'owner/runner'}
        'api repos/owner/runner *' {return $global:dispatch}
        default {throw "Unexpected gh arguments $args"}
    }
}
$global:prepared=0
Start-GameSetup
if ($global:signedIn -or (Test-Path $checkoutPath)) {throw 'Cancellation had side effects.'}
$global:accept='y'
try {Start-GameSetup; throw 'Missing access was not detected.'}
catch {if ($_ -notmatch 'Cannot access') {throw}}
if (!$global:signedIn -or $global:clones) {throw 'Cloned before sign-in and access.'}
$global:access=$true
$env:LOCALAPPDATA=Join-Path $base 'Local data'
$null=New-Item -ItemType Directory "$env:LOCALAPPDATA\Roblox" -Force
Set-Content "$env:LOCALAPPDATA\Roblox\mcp.bat" ''
Start-GameSetup
if ($global:clones -ne 1 -or $global:prepared -ne 1) {throw 'First setup did not prepare a preview.'}
if ($global:installs -ne 2) {throw 'The pinned tools and Studio plugin should each be installed once.'}
if ($global:t3Runs) {throw 'Setup tried to use a missing T3 environment.'}
$null=New-Item -ItemType Directory "$env:T3CODE_HOME\userdata" -Force
Set-Content "$env:T3CODE_HOME\userdata\server-runtime.json" '{}'
Set-Content "$checkoutPath\unfinished.txt" 'unsaved work'
Start-GameSetup
if ($global:t3Runs -ne 1) {throw 'The active T3 environment missed setup.'}
if ($global:clones -ne 1 -or (Get-Content "$checkoutPath\unfinished.txt") -ne 'unsaved work') {
    throw 'Existing project was replaced.'
}
$global:role='READ'
$before=$global:installs
$rows=& "$checkoutPath\tools\setup.ps1" -Inspect -Json | ConvertFrom-Json
if ($LASTEXITCODE -or $before -ne $global:installs -or $global:t3Runs -ne 1) {throw 'Inspection changed setup or required runner write access.'}
foreach ($name in 'Push game branches','Runner write access') {
    $row=$rows | Where-Object name -eq $name
    if (!$row -or $row.ok -or $row.required -or !$row.fix) {throw "Incorrect access report for $name"}
}
git -C $checkoutPath remote set-url origin https://github.com/other/game.git
try {Start-GameSetup; throw 'Accepted unrelated checkout.'}
catch {if ($_ -notmatch 'different repository') {throw}}
if ($global:prepared -ne 2) {throw 'Unexpected preview count.'}
