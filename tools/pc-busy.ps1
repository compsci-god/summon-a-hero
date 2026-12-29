<#
.SYNOPSIS
Checks whether the user is actively gaming, in a fullscreen app, or dictating before an agent opens a visible window.

.DESCRIPTION
Runs a fast, read-only check of the live Windows session:
1. Active game in focus (known game processes, Unreal *-Win64-Shipping games, or any fullscreen
   non-browser/non-media app). Fullscreen browsers and media players are allowed so watching a
   video does not mark the PC busy.
2. Active dictation microphone (Windows microphone capability store, ignoring always-on background
   recorders, voice changers, and voice chat apps like Medal, Discord, OBS, or Voicemod).
3. Roblox players or launchers in any Windows session, including disconnected desktops.

Exits 0 with FREE when safe to open a visible window, or exits 1 with BUSY when the user is busy.
Pass -WaitSeconds <n> to wait once and re-check before returning BUSY.

.EXAMPLE
powershell -ExecutionPolicy Bypass -File tools\pc-busy.ps1
powershell -ExecutionPolicy Bypass -File tools\pc-busy.ps1 -WaitSeconds 5
powershell -ExecutionPolicy Bypass -File tools\pc-busy.ps1 -Json
#>
[CmdletBinding()]
param(
    # When busy on the first check, wait this many seconds and check one more time.
    [ValidateRange(0, 60)]
    [int]$WaitSeconds = 0,
    # Process IDs owned by the caller to ignore for foreground game, fullscreen-app, and running-game checks.
    [int[]]$IgnorePid = @(),
    # Emit structured JSON instead of a single summary line.
    [switch]$Json,
    # Define helper functions without running the live check (for offline tests).
    [switch]$LoadOnly
)

$ErrorActionPreference = 'Stop'

$script:PcBusyGameProcesses = @(
    'osu!'
    'RobloxPlayerBeta'
    'RobloxStudioBeta'
    'Minecraft'
    'javaw'
    'cs2'
    'r5apex'
    'r5apex_dx12'
    'RainbowSix'
    'Phasmophobia'
    'VRChat'
    'portal2'
    'Content Warning'
    'NewWorld'
    'PEAK'
    'MHUR'
    'Redmatch 2'
    'ShiftAtMidnight'
    'League of Legends'
    'GenshinImpact'
    'RocketLeague'
    'Overwatch'
    'eldenring'
    'Terraria'
    'Stardew Valley'
    'GeometryDash'
    'Celeste'
    'Hollow Knight'
)

$script:PcBusyBrowserOrMediaProcesses = @(
    'chrome'
    'msedge'
    'firefox'
    'brave'
    'opera'
    'vivaldi'
    'vlc'
    'mpv'
    'mpc-hc'
    'mpc-hc64'
    'potplayermini64'
    'wmplayer'
    'Video.UI'
    'Microsoft.Media.Player'
)

$script:PcBusyShellProcesses = @(
    'explorer'
    'ShellExperienceHost'
    'SearchHost'
    'StartMenuExperienceHost'
    'LockApp'
    'ApplicationFrameHost'
    'dwm'
)

$script:PcBusyIgnoredMicApps = @(
    'MedalEncoder'
    'Medal'
    'Discord'
    'DiscordPTB'
    'DiscordCanary'
    'Teams'
    'ms-teams'
    'Zoom'
    'obs64'
    'obs32'
    'ow-obs'
    'ow-electron-obs'
    'Streamlabs OBS'
    'Voicemod'
    'voice-changer-native-client'
    'easeus.evw.vchanger'
    'rtaivc'
    'voicemeeter'
    'voicemeeterpro'
    'voicemeeter8'
    'NVIDIA Broadcast'
    'RTXVoice'
    'SteelSeriesGG'
    'Sonar'
    'audiodg'
    'steam'
    'RiotClientServices'
    'Microsoft.XboxGamingOverlay'
    'Microsoft.GamingApp'
)

function Initialize-PcBusyNative {
    <# Loads minimal Win32 P/Invoke helpers for foreground window and monitor bounds. #>
    if ('AutomatoesPcBusyNative' -as [type]) {
        return
    }
    $code = @'
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class AutomatoesPcBusyNative {
    [StructLayout(LayoutKind.Sequential)]
    public struct RECT {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Auto)]
    public struct MONITORINFO {
        public int cbSize;
        public RECT rcMonitor;
        public RECT rcWork;
        public uint dwFlags;
    }

    private const uint MONITOR_DEFAULTTONEAREST = 2;

    [DllImport("user32.dll")]
    public static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);

    [DllImport("user32.dll")]
    private static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);

    [DllImport("user32.dll")]
    private static extern IntPtr MonitorFromWindow(IntPtr hwnd, uint dwFlags);

    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    private static extern bool GetMonitorInfo(IntPtr hMonitor, ref MONITORINFO lpmi);

    [DllImport("user32.dll")]
    private static extern bool IsIconic(IntPtr hWnd);

    [DllImport("user32.dll")]
    private static extern bool IsWindowVisible(IntPtr hWnd);

    public static int GetWindowPid(IntPtr hWnd) {
        if (hWnd == IntPtr.Zero) {
            return 0;
        }
        uint pid = 0;
        GetWindowThreadProcessId(hWnd, out pid);
        return unchecked((int)pid);
    }

    public static string GetTitle(IntPtr hWnd) {
        if (hWnd == IntPtr.Zero) {
            return "";
        }
        StringBuilder sb = new StringBuilder(256);
        int len = GetWindowText(hWnd, sb, sb.Capacity);
        return len > 0 ? sb.ToString(0, len) : "";
    }

    public static bool IsWindowFullscreen(IntPtr hWnd) {
        if (hWnd == IntPtr.Zero || !IsWindowVisible(hWnd) || IsIconic(hWnd)) {
            return false;
        }
        RECT winRect;
        if (!GetWindowRect(hWnd, out winRect)) {
            return false;
        }
        IntPtr mon = MonitorFromWindow(hWnd, MONITOR_DEFAULTTONEAREST);
        if (mon == IntPtr.Zero) {
            return false;
        }
        MONITORINFO mi = new MONITORINFO();
        mi.cbSize = Marshal.SizeOf(typeof(MONITORINFO));
        if (!GetMonitorInfo(mon, ref mi)) {
            return false;
        }
        int tol = 2;
        return winRect.Left <= mi.rcMonitor.Left + tol
            && winRect.Top <= mi.rcMonitor.Top + tol
            && winRect.Right >= mi.rcMonitor.Right - tol
            && winRect.Bottom >= mi.rcMonitor.Bottom - tol;
    }
}
'@
    Add-Type -TypeDefinition $code -Language CSharp | Out-Null
}

function ConvertFrom-MicConsentKeyName {
    <# Pure. Converts a ConsentStore\microphone subkey name into a clean app or process name. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$KeyName,
        [switch]$NonPackaged
    )
    if ($NonPackaged) {
        $normalized = $KeyName -replace '#', '\'
        return [IO.Path]::GetFileNameWithoutExtension($normalized)
    }
    $underscore = $KeyName.IndexOf('_')
    if ($underscore -gt 0) {
        return $KeyName.Substring(0, $underscore)
    }
    return $KeyName
}

function Test-PcBusyProcessInList {
    <# Pure. Case-insensitive membership check against a list of process names. #>
    [CmdletBinding()]
    param(
        [AllowEmptyString()]
        [string]$Name = '',
        [string[]]$List = @()
    )
    if ([string]::IsNullOrWhiteSpace($Name)) {
        return $false
    }
    $needle = $Name.Trim()
    foreach ($item in $List) {
        if ($needle.Equals($item, [StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }
    return $false
}

function Test-PcBusyGameProcess {
    <# Pure. True when the foreground process name is a known game or Unreal shipping build. #>
    [CmdletBinding()]
    param(
        [AllowEmptyString()]
        [string]$ProcessName = ''
    )
    if ([string]::IsNullOrWhiteSpace($ProcessName)) {
        return $false
    }
    if (Test-PcBusyProcessInList -Name $ProcessName -List $script:PcBusyGameProcesses) {
        return $true
    }
    if ($ProcessName -match '-Win64-Shipping$' -or $ProcessName -match '-WinGDK-Shipping$') {
        return $true
    }
    return $false
}

function Get-PcBusyDictationMicApps {
    <# Pure. Filters active microphone apps down to likely dictation or active foreground voice use. #>
    [CmdletBinding()]
    param(
        [AllowEmptyCollection()]
        [string[]]$ActiveMicApps = @()
    )
    $result = New-Object System.Collections.Generic.List[string]
    foreach ($app in @($ActiveMicApps)) {
        if ([string]::IsNullOrWhiteSpace($app)) {
            continue
        }
        if (Test-PcBusyProcessInList -Name $app -List $script:PcBusyIgnoredMicApps) {
            continue
        }
        if (-not $result.Contains($app)) {
            $result.Add($app)
        }
    }
    return @($result)
}

function Test-PcBusySnapshot {
    <#
    .SYNOPSIS
    Pure. Decides whether the user is busy from one desktop snapshot.
    .DESCRIPTION
    Returns an object with Busy, Reasons, Detail, ForegroundProcess, ForegroundPid, ForegroundTitle,
    IsFullscreen, ActiveMicApps, DictationMicApps, RunningGameProcesses, RobloxSessions, and IgnoredPids.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [psobject]$Snapshot,
        [int[]]$IgnorePid = @()
    )

    $proc = if ($null -ne $Snapshot.ForegroundProcess) { [string]$Snapshot.ForegroundProcess } else { '' }
    $foregroundPid = if ($Snapshot.PSObject.Properties['ForegroundPid'] -and $null -ne $Snapshot.ForegroundPid) {
        [int]$Snapshot.ForegroundPid
    } else {
        0
    }
    $title = if ($null -ne $Snapshot.ForegroundTitle) { [string]$Snapshot.ForegroundTitle } else { '' }
    $isFullscreen = [bool]$Snapshot.IsFullscreen
    $activeMic = @($Snapshot.ActiveMicApps | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    $dictationMic = @(Get-PcBusyDictationMicApps -ActiveMicApps $activeMic)
    $runningGames = if ($Snapshot.PSObject.Properties['RunningGameProcesses']) {
        @($Snapshot.RunningGameProcesses | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    } else {
        @()
    }
    $ignoreSet = @($IgnorePid | Where-Object { $_ -gt 0 } | Sort-Object -Unique)
    $foregroundIgnored = $foregroundPid -gt 0 -and ($ignoreSet -contains $foregroundPid)

    $reasons = New-Object System.Collections.Generic.List[string]
    $details = New-Object System.Collections.Generic.List[string]
    $robloxSessions = @()
    if ($Snapshot.PSObject.Properties['RobloxSessions']) {
        $robloxSessions = @($Snapshot.RobloxSessions)
    }

    if ($foregroundIgnored) {
        # Self-owned foreground window: skip game, fullscreen-app, and running-game checks.
    } elseif (Test-PcBusyGameProcess -ProcessName $proc) {
        $reasons.Add('game')
        $details.Add("game: $proc")
    } elseif (
        $isFullscreen -and
        -not [string]::IsNullOrWhiteSpace($proc) -and
        -not (Test-PcBusyProcessInList -Name $proc -List $script:PcBusyBrowserOrMediaProcesses) -and
        -not (Test-PcBusyProcessInList -Name $proc -List $script:PcBusyShellProcesses)
    ) {
        $reasons.Add('fullscreen-app')
        $details.Add("fullscreen-app: $proc")
    } elseif ([string]::IsNullOrWhiteSpace($proc) -and $runningGames.Count -gt 0) {
        # Fallback when the caller runs on a restricted desktop where GetForegroundWindow returns 0.
        $reasons.Add('running-game')
        $details.Add("running-game: $($runningGames -join ', ')")
    }

    if ($robloxSessions.Count -gt 0) {
        $reasons.Add('roblox-running')
        $details.Add("Roblox in Windows session(s) $($robloxSessions -join ', '). Do not start a new Remote Desktop connection.")
    }
    if ($dictationMic.Count -gt 0) {
        $reasons.Add('dictation')
        $details.Add("dictation: $($dictationMic -join ', ')")
    }

    $busy = $reasons.Count -gt 0
    $summary = if ($busy) {
        "BUSY ($($details -join '; '))"
    } else {
        if ($foregroundIgnored -and -not [string]::IsNullOrWhiteSpace($proc)) {
            "FREE (ignored foreground $proc pid $foregroundPid)"
        } elseif (-not [string]::IsNullOrWhiteSpace($proc)) {
            "FREE (foreground $proc)"
        } else {
            'FREE'
        }
    }

    return [pscustomobject]@{
        Busy                 = $busy
        Reasons              = [string[]]@($reasons)
        Detail               = $summary
        ForegroundProcess    = $proc
        ForegroundPid        = [int]$foregroundPid
        ForegroundTitle      = $title
        IsFullscreen         = $isFullscreen
        ActiveMicApps        = [string[]]@($activeMic)
        DictationMicApps     = [string[]]@($dictationMic)
        RunningGameProcesses = [string[]]@($runningGames)
        RobloxSessions       = [int[]]$robloxSessions
        IgnoredPids          = [int[]]$ignoreSet
    }
}

function Get-PcBusyActiveMicApps {
    <# Reads currently active microphone apps from the Windows CapabilityAccessManager registry. #>
    param([object[]]$Processes = @(Get-Process))
    $base = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone'
    if (-not (Test-Path -LiteralPath $base)) {
        return @()
    }

    $runningNames = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($p in $Processes) {
        if (-not [string]::IsNullOrWhiteSpace($p.ProcessName)) {
            [void]$runningNames.Add($p.ProcessName)
        }
    }

    $active = New-Object System.Collections.Generic.List[string]

    foreach ($child in @(Get-ChildItem -LiteralPath $base -ErrorAction SilentlyContinue)) {
        if ($child.PSChildName -eq 'NonPackaged') {
            continue
        }
        $props = Get-ItemProperty -LiteralPath $child.PSPath -ErrorAction SilentlyContinue
        if ($null -ne $props -and $props.LastUsedTimeStart -gt 0 -and $props.LastUsedTimeStop -eq 0) {
            $name = ConvertFrom-MicConsentKeyName -KeyName $child.PSChildName
            if (-not [string]::IsNullOrWhiteSpace($name) -and -not $active.Contains($name)) {
                $active.Add($name)
            }
        }
    }

    $nonPackaged = Join-Path $base 'NonPackaged'
    if (Test-Path -LiteralPath $nonPackaged) {
        foreach ($child in @(Get-ChildItem -LiteralPath $nonPackaged -ErrorAction SilentlyContinue)) {
            $props = Get-ItemProperty -LiteralPath $child.PSPath -ErrorAction SilentlyContinue
            if ($null -ne $props -and $props.LastUsedTimeStart -gt 0 -and $props.LastUsedTimeStop -eq 0) {
                $name = ConvertFrom-MicConsentKeyName -KeyName $child.PSChildName -NonPackaged
                # Ignore stale registry rows left behind by a crashed Win32 app that is no longer running.
                if (-not [string]::IsNullOrWhiteSpace($name) -and $runningNames.Contains($name) -and -not $active.Contains($name)) {
                    $active.Add($name)
                }
            }
        }
    }

    return @($active)
}

function Get-PcBusyRobloxSessions {
    # Match the Desk cold-start check. Never include account names, commands or window titles.
    param([object[]]$Processes)
    $sessions = foreach ($p in $Processes) {
        if ($p.ProcessName -in 'RobloxPlayerBeta','RobloxPlayer','RobloxPlayerLauncher','Windows10Universal') {
            [int]$p.SessionId
        }
    }
    $sessions | Sort-Object -Unique
}

function Get-PcBusyRunningGameProcesses {
    <# Lists known game processes currently running in the caller's Windows session. #>
    param(
        [object[]]$Processes = @(Get-Process),
        [int[]]$IgnorePid = @()
    )
    $mySession = (Get-Process -Id $PID).SessionId
    $ignoreSet = @($IgnorePid | Where-Object { $_ -gt 0 })
    $found = New-Object System.Collections.Generic.List[string]
    foreach ($p in $Processes) {
        if ($p.SessionId -ne $mySession) {
            continue
        }
        if ($ignoreSet -contains [int]$p.Id) {
            continue
        }
        $name = [string]$p.ProcessName
        if ((Test-PcBusyGameProcess -ProcessName $name) -and -not $found.Contains($name)) {
            $found.Add($name)
        }
    }
    return @($found)
}

function Get-PcBusyLiveSnapshot {
    <# Samples foreground window, fullscreen state, and active microphone apps. #>
    [CmdletBinding()]
    param(
        [int[]]$IgnorePid = @()
    )
    Initialize-PcBusyNative
    $hwnd = [AutomatoesPcBusyNative]::GetForegroundWindow()
    $procName = ''
    $pidVal = [AutomatoesPcBusyNative]::GetWindowPid($hwnd)
    if ($pidVal -gt 0) {
        $procObj = Get-Process -Id $pidVal -ErrorAction SilentlyContinue
        if ($null -ne $procObj) {
            $procName = [string]$procObj.ProcessName
        }
    }
    $title = [AutomatoesPcBusyNative]::GetTitle($hwnd)
    $isFullscreen = [AutomatoesPcBusyNative]::IsWindowFullscreen($hwnd)
    $processes = @(Get-Process -ErrorAction Stop)
    $micApps = @(Get-PcBusyActiveMicApps -Processes $processes)
    $runningGames = if ([string]::IsNullOrWhiteSpace($procName)) {
        @(Get-PcBusyRunningGameProcesses -Processes $processes -IgnorePid $IgnorePid)
    } else {
        @()
    }

    return [pscustomobject]@{
        ForegroundProcess    = $procName
        ForegroundPid        = [int]$pidVal
        ForegroundTitle      = $title
        IsFullscreen         = $isFullscreen
        ActiveMicApps        = $micApps
        RunningGameProcesses = $runningGames
        RobloxSessions       = @(Get-PcBusyRobloxSessions -Processes $processes)
    }
}

function Invoke-PcBusyCheck {
    <# Runs one live busy check, optionally waiting once and re-checking if busy. #>
    [CmdletBinding()]
    param(
        [int]$WaitSeconds = 0,
        [int[]]$IgnorePid = @(),
        [scriptblock]$SnapshotProvider = $null,
        [scriptblock]$SleepAction = $null
    )
    if ($null -eq $SnapshotProvider) {
        $SnapshotProvider = { Get-PcBusyLiveSnapshot -IgnorePid $IgnorePid }
    }
    if ($null -eq $SleepAction) {
        $SleepAction = { param([int]$s) Start-Sleep -Seconds $s }
    }

    $waited = 0
    $result = Test-PcBusySnapshot -Snapshot (& $SnapshotProvider) -IgnorePid $IgnorePid
    if ($result.Busy -and $WaitSeconds -gt 0) {
        & $SleepAction $WaitSeconds
        $waited = $WaitSeconds
        $result = Test-PcBusySnapshot -Snapshot (& $SnapshotProvider) -IgnorePid $IgnorePid
    }

    return [pscustomobject]@{
        Busy                 = $result.Busy
        Reasons              = $result.Reasons
        Detail               = $result.Detail
        ForegroundProcess    = $result.ForegroundProcess
        ForegroundPid        = $result.ForegroundPid
        ForegroundTitle      = $result.ForegroundTitle
        IsFullscreen         = $result.IsFullscreen
        ActiveMicApps        = $result.ActiveMicApps
        DictationMicApps     = $result.DictationMicApps
        RunningGameProcesses = $result.RunningGameProcesses
        RobloxSessions       = $result.RobloxSessions
        IgnoredPids          = $result.IgnoredPids
        WaitedSeconds        = $waited
    }
}

if ($MyInvocation.InvocationName -ne '.' -and -not $LoadOnly) {
    $res = Invoke-PcBusyCheck -WaitSeconds $WaitSeconds -IgnorePid $IgnorePid
    if ($Json) {
        $res | ConvertTo-Json -Compress
    } else {
        Write-Output $res.Detail
    }
    if ($res.Busy) {
        exit 1
    }
    exit 0
}
