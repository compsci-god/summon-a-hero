# The standalone starter contains only Setup.cmd, this script and studio-path.ps1.
[CmdletBinding()]
param([string]$Destination = (Join-Path $env:USERPROFILE 'Dev\automatoes-simulator'))

$ErrorActionPreference = 'Stop'
$repo='kimberlite22/automatoes-simulator'
. "$PSScriptRoot\studio-path.ps1"
$env:PATH="$env:USERPROFILE\.rokit\bin;$env:PATH"

function Install-GamePackage([string]$Id) {
    if (!(Get-Command winget -ErrorAction SilentlyContinue)) {
        throw "Windows App Installer is missing. Install $Id manually and reopen Setup.cmd."
    }
    & winget install --id $Id --exact --source winget
    if ($LASTEXITCODE) {
        if ($Id -eq 'Roblox.RobloxStudio') {
            throw 'Studio installation failed. Download the latest installer from https://create.roblox.com/ and reopen Setup.cmd.'
        }
        throw "Windows could not install $Id. Finish the installation and reopen Setup.cmd."
    }
    $env:PATH="$env:USERPROFILE\.rokit\bin;"+[Environment]::GetEnvironmentVariable('Path','Machine')+';'+
        [Environment]::GetEnvironmentVariable('Path','User')+";$env:PATH"
}

function Install-GameRokit {
    $arch=if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') {'aarch64'} else {'x86_64'}
    $hash=if ($arch -eq 'aarch64') {
        'aff0e76e304fdc938cffa5b7ee1e183a052acac541868b4271192f20c734282a'
    } else {
        'f9ba1704014ff67d51e8005f605955c7c26d2429a5312a9419dc477fc310e96d'
    }
    $temp=Join-Path ([IO.Path]::GetTempPath()) ('rokit-'+[guid]::NewGuid().ToString('N'))
    $null=New-Item -ItemType Directory -Path $temp
    try {
        $zip=Join-Path $temp 'rokit.zip'
        Invoke-WebRequest "https://github.com/rojo-rbx/rokit/releases/download/v1.2.0/rokit-1.2.0-windows-$arch.zip" -UseBasicParsing -OutFile $zip
        if ((Get-FileHash $zip).Hash -ne $hash) {throw 'Rokit download failed verification. Nothing from this download was installed.'}
        Expand-Archive -LiteralPath $zip -DestinationPath $temp
        & "$temp\rokit.exe" self-install
        if ($LASTEXITCODE) {throw 'Rokit installation failed. Reopen Setup.cmd to retry.'}
    } finally {
        foreach ($file in 'rokit.zip','rokit.exe') {
            $path=Join-Path $temp $file
            if (Test-Path -LiteralPath $path) {Remove-Item -LiteralPath $path -Force}
        }
        if (!(Get-ChildItem -LiteralPath $temp -Force)) {Remove-Item -LiteralPath $temp}
    }
}

function Get-GameCheckout([string]$Path) {
    if (!(Test-Path -LiteralPath $Path)) {
        $null=New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Path)
        & gh repo clone $repo $Path | Out-Host
        if ($LASTEXITCODE) {throw "GitHub could not clone $repo to $Path."}
    }
    if (!(Test-Path -LiteralPath (Join-Path $Path '.git'))) {
        throw "$Path already exists outside a Simulator checkout. No files replaced. Choose a different folder with -Destination."
    }
    $origin=git -C $Path remote get-url origin
    if ($LASTEXITCODE -or $origin -notmatch '^(https://github\.com/|git@github\.com:|ssh://git@github\.com/)kimberlite22/automatoes-simulator(?:\.git)?/?$') {
        throw "The folder $Path belongs to a different repository. No files replaced. Choose a different folder with -Destination."
    }
    if (!(Test-Path -LiteralPath "$Path\tools\setup.ps1")) {
        throw "This checkout has no setup script. Check its branch in $Path."
    }
    return (Resolve-Path -LiteralPath $Path).ProviderPath
}

function Start-GameSetup {
    $here=Split-Path -Parent $PSScriptRoot
    if (Test-Path -LiteralPath "$here\.git") { $Destination=$here }
    $packages=[ordered]@{'git'='Git.Git'; 'gh'='GitHub.cli'; 'node'='OpenJS.NodeJS.LTS'}
    $missing=@(foreach ($app in $packages.Keys) {
        if (!(Get-Command $app -ErrorAction SilentlyContinue)) { $packages[$app] }
        elseif ($app -eq 'node') {
            $version=& node --version
            if ($LASTEXITCODE -or "$version" -notmatch '^v(\d+)\.' -or [int]$Matches[1] -lt 18) { $packages[$app] }
        }
    })
    if (!(Find-GameStudio)) { $missing+='Roblox.RobloxStudio' }
    if (!(Get-Command rokit -ErrorAction SilentlyContinue)) { $missing+='Rokit' }
    Write-Host "Automatoes Simulator  $Destination"
    if ($missing.Count) {Write-Host "Missing packages  $($missing -join ', ')"}
    Write-Host 'Setup installs missing packages, the project tools and the Rojo Studio plugin.'
    Write-Host 'It uses your GitHub account and keeps any existing checkout on its current branch.'
    if ((Read-Host 'Continue? [y/N]') -notin 'y','yes') {Write-Host 'Setup cancelled.'; return}

    foreach ($id in $missing) {
        if ($id -in 'Git.Git','GitHub.cli') {Install-GamePackage $id}
    }
    & gh api user --silent
    if ($LASTEXITCODE) {
        & gh auth login --hostname github.com --web --git-protocol https
        if ($LASTEXITCODE) {throw 'GitHub sign-in did not finish. Reopen Setup.cmd to retry.'}
    }
    & gh repo view $repo --json nameWithOwner | Out-Null
    if ($LASTEXITCODE) {throw "Cannot access $repo. Check your account, connection and invitation before retrying."}
    $checkout=Get-GameCheckout $Destination
    foreach ($id in $missing) {
        if ($id -eq 'Rokit') {Install-GameRokit}
        elseif ($id -notin 'Git.Git','GitHub.cli') {Install-GamePackage $id}
    }
    & "$checkout\tools\setup.ps1"
    if ($LASTEXITCODE) {throw 'Some required components are missing. Reopen Setup.cmd after fixing the reported items.'}
    $report=& "$checkout\tools\open-game.ps1" -Source Local -Prepare | ConvertFrom-Json
    if (!$report.file -or !(Test-Path -LiteralPath $report.file)) {throw 'No preview was produced.'}
    Write-Host "Prepared local preview  $($report.file)"
    Write-Host 'Studio access requires signing in to Roblox Studio and enabling its MCP server in Assistant settings.'
    $t3Home = if ($env:T3CODE_HOME) { $env:T3CODE_HOME } else { Join-Path $env:USERPROFILE '.t3' }
    if (!(Test-Path -LiteralPath "$checkout\tools\t3-client.mjs")) {
        Write-Host "Open this project in T3  $checkout"
        Write-Host 'This checkout predates automatic T3 setup. Update the checkout to get Setup T3.cmd.'
    } elseif (!(Test-Path -LiteralPath "$t3Home\userdata\server-runtime.json")) {
        Write-Host "To finish T3 setup, open T3 Code and run $checkout\Setup T3.cmd"
    } else {
        Write-Host 'T3 can add this project, set worktree mode and install the five actions and two MCP servers.'
        Write-Host 'The browser will ask for Full access. Setup requests revocation when it finishes.'
        if ((Read-Host 'Configure T3 now? [Y/n]') -in '','y','yes') {
            & node "$checkout\tools\t3-setup.mjs" --apply
            if ($LASTEXITCODE) {throw 'The game is ready. T3 setup is incomplete. Run Setup T3.cmd to retry.'}
        } else {
            Write-Host "T3 setup skipped. Run $checkout\Setup T3.cmd to add it later."
        }
    }
}

if ($MyInvocation.InvocationName -ne '.') {Start-GameSetup}
