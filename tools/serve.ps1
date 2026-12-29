<#
Allocate one loopback Rojo port per checkout. -Prepare only reserves a port.
A checkout can reconnect on that port after switching threads or restarting T3.
#>
[CmdletBinding()]
param(
    [ValidateRange(0,65535)][int]$Port=0,
    [switch]$Prepare,
    [switch]$Full,
    [switch]$Json
)

$ErrorActionPreference='Stop'
$root=(Resolve-Path -LiteralPath (Split-Path -Parent $PSScriptRoot)).Path
$shared=git -C $root rev-parse --path-format=absolute --git-common-dir
if ($LASTEXITCODE -ne 0) {throw 'Expected a Git worktree.'}
$directory=Join-Path $shared 'rojo-ports'
$null=New-Item -ItemType Directory -Force -Path $directory
$mutex=[Threading.Mutex]::new($false,'AutomatoesSimulatorRojoPorts')
$locked=$false

function Test-FreeRojoPort([int]$Candidate) {
    $tcp=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,$Candidate)
    try { $tcp.Start(); return $true }
    catch [Net.Sockets.SocketException] {return $false}
    finally { $tcp.Stop() }
}

try {
    try { $locked=$mutex.WaitOne(15000) } catch [Threading.AbandonedMutexException] { $locked=$true }
    if (-not $locked) {throw 'Another serve.ps1 kept the Rojo port list locked for 15 seconds, so no port was chosen. Run this again when it finishes.'}
    $reserved=@{}
    $mine=0
    foreach($entry in Get-ChildItem -LiteralPath $directory -Filter '*.port' -File) {
        if ($entry.BaseName -notmatch '^\d+$') {continue}
        $owner=[IO.File]::ReadAllText($entry.FullName).Trim()
        if ($owner -eq $root) { $mine=[int]$entry.BaseName }
        elseif ($owner -and (Test-Path -LiteralPath (Join-Path $owner '.git'))) {
            $reserved[[int]$entry.BaseName]=$owner
        }
    }
    if ($mine -and $Port -and $mine -ne $Port) {throw "Worktree already assigned port $mine."}
    if ($mine) { $Port=$mine }
    if ($Port -and $reserved.ContainsKey($Port)) {throw "Port $Port belongs to $($reserved[$Port])"}
    if (-not $Port) {
        foreach ($candidate in 35872..36871) {
            if (!$reserved.ContainsKey($candidate) -and (Test-FreeRojoPort $candidate)) {
                $Port=$candidate
                break
            }
        }
        if (!$Port) {throw "Ports 35872 to 36871 are taken. Specify another free port with -Port."}
    }
    if ((!$Prepare -or !$mine) -and !(Test-FreeRojoPort $Port)) {throw "Port $Port is already in use. No second sync was started."}
    [IO.File]::WriteAllText((Join-Path $directory "$Port.port"),$root)
} finally {
    if ($locked) {$mutex.ReleaseMutex()}
    $mutex.Dispose()
}

$branch=git -C $root branch --show-current
# The Rojo plugin in Studio refuses private IP addresses such as 127.0.0.1 but accepts this name.
$address='localhost'
$project='default.project.json'
if ($Json) {
    [PSCustomObject]@{worktree=$root;branch=$branch;address=$address;port=$Port;project=$project} | ConvertTo-Json -Compress
} else {
    Write-Host "Rojo   $branch   ${address}:$Port   $root"
}
if ($Prepare) {return}
Push-Location $root
try {
    Write-Host 'Syncing scripts and remotes only. Map, lighting and models live in Roblox Studio.'
    & rojo serve $project --address 127.0.0.1 --port $Port
    if ($LASTEXITCODE) {throw "Rojo exited with status $LASTEXITCODE."}
} finally {Pop-Location}
