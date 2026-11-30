<#
.SYNOPSIS
    Captures a WPR trace of an application launch and measures how long the launch took.

.DESCRIPTION
    Flow:
      1. Starts WPR with profiles suited for "why is this slow" analysis
         (CPU sampling, disk I/O, file I/O, optionally registry).
      2. Inserts a marker "APP_LAUNCH_START" into the trace and starts the app
         (or asks you to start it manually - e.g. Start menu / Store app).
      3. You press ENTER the moment the app is really usable (not just the splash screen).
      4. Inserts a marker "APP_LAUNCH_READY", stops WPR and saves the .etl file.
      5. Writes a small JSON file next to the trace with the measured time and machine info.
         04-Open-TraceInWpa.ps1 reads it automatically.

    The two markers appear in WPA under "System Activity > Marks", so you can zoom
    exactly to the launch window during analysis.

    TIPS FOR A GOOD TRACE
      - Cold start (first launch after reboot) is usually what users complain about.
        For that: reboot, log on, wait ~2 minutes for the system to settle, then run this.
      - Warm start = second launch. Capture both if you can; the difference tells you a lot
        (big difference = disk/caching problem, small difference = CPU/network/wait problem).
      - Close other heavy apps so the trace is not polluted.

.PARAMETER AppPath
    Optional. Full path of the .exe to start. If omitted, you start the app yourself
    when the script tells you to.

.PARAMETER AppArguments
    Optional command-line arguments for the app.

.PARAMETER OutputFolder
    Where the .etl and .json are saved. Default C:\Traces.

.PARAMETER Label
    Short name used in the file name, e.g. "Outlook-Cold". Default "AppLaunch".

.PARAMETER IncludeRegistry
    Adds the Registry profile. Useful when you suspect slow policy/registry reads
    (e.g. many Intune/GPO settings, profile issues). Makes the trace larger.

.PARAMETER FileMode
    Records straight to disk instead of a memory ring buffer. Use for launches
    taking longer than ~1 minute so the start of the trace is not overwritten.

.EXAMPLE
    .\01-Start-AppLaunchTrace.ps1 -AppPath "C:\Program Files\Microsoft Office\root\Office16\OUTLOOK.EXE" -Label Outlook-Cold

.EXAMPLE
    # Manual start (Store app, shortcut, etc.)
    .\01-Start-AppLaunchTrace.ps1 -Label NewTeams
#>
[CmdletBinding()]
param(
    [string]$AppPath,
    [string]$AppArguments,
    [string]$OutputFolder = 'C:\Traces',
    [string]$Label = 'AppLaunch',
    [switch]$IncludeRegistry,
    [switch]$FileMode
)

# Stop on any PowerShell error so we never leave a half-configured state unnoticed.
$ErrorActionPreference = 'Stop'

# --- Pre-flight checks ------------------------------------------------------------
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { throw 'Run this script from an elevated PowerShell (Run as administrator).' }

if ($AppPath -and -not (Test-Path $AppPath)) { throw "AppPath not found: $AppPath" }

# Only one WPR recording can run at a time.
$status = (& wpr.exe -status 2>&1) -join ' '
if ($status -notmatch 'not recording') {
    throw "A WPR recording is already running. Run 'wpr -cancel' (discard) or 'wpr -stop <file>.etl' (save) first."
}

# Create the output folder if needed.
New-Item -ItemType Directory -Path $OutputFolder -Force | Out-Null

# File names: <Label>_<Computer>_<yyyyMMdd-HHmmss>.etl / .json
$stamp    = Get-Date -Format 'yyyyMMdd-HHmmss'
$baseName = '{0}_{1}_{2}' -f $Label, $env:COMPUTERNAME, $stamp
$etlPath  = Join-Path $OutputFolder "$baseName.etl"
$jsonPath = Join-Path $OutputFolder "$baseName.json"

# --- Build the WPR start command ---------------------------------------------------
# Built-in profiles (list them all with: wpr -profiles)
#   GeneralProfile : broad first-level triage (processes, threads, basic system activity)
#   CPU            : CPU sampling with call stacks -> "what code is burning CPU"
#   DiskIO         : physical disk reads/writes    -> "is the disk the bottleneck"
#   FileIO         : file open/read/write by name  -> "which files, which process"
#   Registry       : registry access (optional)
$profiles = @('GeneralProfile', 'CPU', 'DiskIO', 'FileIO')
if ($IncludeRegistry) { $profiles += 'Registry' }

# WPR syntax: wpr -start P1 -start P2 ... [-filemode]
$wprArgs = @()
foreach ($p in $profiles) { $wprArgs += '-start'; $wprArgs += $p }
if ($FileMode) { $wprArgs += '-filemode'; $wprArgs += '-recordtempto'; $wprArgs += $OutputFolder }

Write-Host "`nStarting WPR: wpr $($wprArgs -join ' ')" -ForegroundColor Cyan
& wpr.exe @wprArgs
if ($LASTEXITCODE -ne 0) { throw "wpr -start failed with exit code $LASTEXITCODE" }

# Give the trace a few seconds to initialize so the launch is fully inside the recording.
Start-Sleep -Seconds 3

# --- Launch phase ------------------------------------------------------------------
# Marker = a named timestamp inside the trace (visible in WPA > System Activity > Marks).
& wpr.exe -marker 'APP_LAUNCH_START' | Out-Null
$launchTime = Get-Date
$stopwatch  = [System.Diagnostics.Stopwatch]::StartNew()
$appPid     = $null

if ($AppPath) {
    Write-Host "Launching: $AppPath $AppArguments" -ForegroundColor Cyan
    $startParams = @{ FilePath = $AppPath; PassThru = $true }
    if ($AppArguments) { $startParams.ArgumentList = $AppArguments }
    $proc   = Start-Process @startParams
    $appPid = $proc.Id
} else {
    Write-Host "`n>>> START THE APPLICATION NOW (Start menu, shortcut, ...) <<<" -ForegroundColor Yellow
}

# The human decides when the app is "ready" - that is what the user experiences.
Read-Host "`nPress ENTER the moment the app is FULLY USABLE (not just the splash screen)"
$stopwatch.Stop()
& wpr.exe -marker 'APP_LAUNCH_READY' | Out-Null
$readyTime = Get-Date

# Small tail so events right after "ready" are captured as well.
Start-Sleep -Seconds 2

# --- Stop and save -----------------------------------------------------------------
# The second argument is a free-text problem description stored inside the trace.
Write-Host "`nStopping WPR and saving trace (this can take a minute - WPR also generates .NET symbol files)..." -ForegroundColor Cyan
& wpr.exe -stop $etlPath "$Label launch trace"
if ($LASTEXITCODE -ne 0) { throw "wpr -stop failed with exit code $LASTEXITCODE" }

# --- Metadata for the analysis script ----------------------------------------------
# Basic machine context helps when comparing "slow PC" vs "fast PC".
$os   = Get-CimInstance Win32_OperatingSystem
$cpu  = Get-CimInstance Win32_Processor | Select-Object -First 1
$disk = Get-PhysicalDisk -ErrorAction SilentlyContinue | Select-Object FriendlyName, MediaType, BusType

$meta = [ordered]@{
    TraceType           = 'AppLaunch'
    Label               = $Label
    Computer            = $env:COMPUTERNAME
    User                = "$env:USERDOMAIN\$env:USERNAME"
    OS                  = "$($os.Caption) build $($os.BuildNumber)"
    CPU                 = $cpu.Name
    RAM_GB              = [math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
    Disks               = $disk
    MinutesSinceBoot    = [math]::Round(((Get-Date) - $os.LastBootUpTime).TotalMinutes, 1)
    AppPath             = $AppPath
    AppPid              = $appPid
    LaunchTime          = $launchTime.ToString('o')
    ReadyTime           = $readyTime.ToString('o')
    MeasuredLaunchSec   = [math]::Round($stopwatch.Elapsed.TotalSeconds, 2)
    WprProfiles         = $profiles
    EtlFile             = $etlPath
}
$meta | ConvertTo-Json -Depth 4 | Set-Content -Path $jsonPath -Encoding UTF8

Write-Host "`nDone." -ForegroundColor Green
Write-Host "  Measured launch time : $($meta.MeasuredLaunchSec) s"
Write-Host "  Trace                : $etlPath"
Write-Host "  Metadata             : $jsonPath"
Write-Host "`nNext (on the analysis PC): .\04-Open-TraceInWpa.ps1 -EtlPath '$etlPath'`n"
