<#
.SYNOPSIS
    Prepares and opens a WPR trace (.etl) in Windows Performance Analyzer (WPA).

.DESCRIPTION
    Run this on the ANALYSIS machine (where WPA is installed). It:
      1. Finds wpa.exe (Windows ADK install or Microsoft Store version).
      2. Shows the metadata the capture script saved next to the trace (.json):
         machine, disk type, measured launch / desktop-ready time.
      3. Warns about common problems (trace taken right after boot, missing .NET
         symbol folder).
      4. Sets the Microsoft symbol server for this WPA session only, so call stacks
         show function names instead of raw addresses.
      5. Opens the trace in WPA and prints the first steps to follow in WPA.

    Copy these from the traced PC together, into the same folder:
      <name>.etl, <name>.json and the <name>.etl.NGENPDB folder (if it exists).

.PARAMETER EtlPath
    Path to the .etl trace.

.PARAMETER SymbolCache
    Local folder where downloaded Microsoft symbols are cached. Default C:\Symbols.
    The first symbol load downloads a lot (hundreds of MB); later loads are fast.

.EXAMPLE
    .\04-Open-TraceInWpa.ps1 -EtlPath C:\Traces\Outlook-Cold_PC01_20261130-101500.etl
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$EtlPath,
    [string]$SymbolCache = 'C:\Symbols'
)

$ErrorActionPreference = 'Stop'
if (-not (Test-Path $EtlPath)) { throw "Trace not found: $EtlPath" }
$EtlPath = (Resolve-Path $EtlPath).Path

# --- 1. Locate WPA --------------------------------------------------------------------
# Store version registers 'wpa.exe' as an app alias (found by Get-Command);
# ADK version lives in the default Windows Kits folder.
$wpa = (Get-Command wpa.exe -ErrorAction SilentlyContinue).Source
if (-not $wpa) {
    $candidate = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\Windows Performance Toolkit\wpa.exe'
    if (Test-Path $candidate) { $wpa = $candidate }
}
if (-not $wpa) { throw 'wpa.exe not found. Install Windows Performance Toolkit (Windows ADK) or WPA from the Microsoft Store.' }

# --- 2. Show metadata from the capture script -----------------------------------------
$jsonPath = [IO.Path]::ChangeExtension($EtlPath, '.json')
$meta = $null
if (Test-Path $jsonPath) {
    $meta = Get-Content $jsonPath -Raw | ConvertFrom-Json
    Write-Host "`n=== Trace information ===" -ForegroundColor Cyan
    Write-Host "Type     : $($meta.TraceType)   Label: $($meta.Label)"
    Write-Host "Computer : $($meta.Computer)   OS: $($meta.OS)"
    Write-Host "CPU      : $($meta.CPU)   RAM: $($meta.RAM_GB) GB"
    # Disk type matters a lot: an HDD or a nearly full disk explains many slow starts.
    if ($meta.Disks) { Write-Host "Disks    : $(($meta.Disks | ForEach-Object { "$($_.FriendlyName) [$($_.MediaType)/$($_.BusType)]" }) -join '; ')" }
    if ($meta.MeasuredLaunchSec)   { Write-Host "Measured app launch : $($meta.MeasuredLaunchSec) s" -ForegroundColor Yellow }
    if ($meta.DesktopReadySeconds) { Write-Host "Desktop ready (stopwatch) : $($meta.DesktopReadySeconds) s" -ForegroundColor Yellow }
} else {
    Write-Warning "No metadata file ($jsonPath) - trace was not captured with these scripts. Continuing."
}

# --- 3. Sanity warnings --------------------------------------------------------------
# App trace taken shortly after boot is mixed with boot/logon background work.
if ($meta -and $meta.TraceType -eq 'AppLaunch' -and $null -ne $meta.MinutesSinceBoot -and $meta.MinutesSinceBoot -lt 2) {
    Write-Warning "App trace was captured only $($meta.MinutesSinceBoot) min after boot - background boot activity may distort it."
}
# WPR saves .NET symbols into <name>.etl.NGENPDB. Without it, stacks inside .NET apps
# (many modern apps, Intune Management Extension, etc.) show as unknown.
if (-not (Test-Path "$EtlPath.NGENPDB")) {
    Write-Host "Note: no '$(Split-Path $EtlPath -Leaf).NGENPDB' folder next to the trace. Fine for native apps; for .NET apps copy it from the traced PC." -ForegroundColor DarkYellow
}

# --- 4. Symbol path (this WPA session only) -------------------------------------------
# _NT_SYMBOL_PATH set in this PowerShell process is inherited by WPA started from it.
# Nothing is changed permanently on the machine.
# Format: srv*<local cache>*<symbol server>
New-Item -ItemType Directory -Path $SymbolCache -Force | Out-Null
$env:_NT_SYMBOL_PATH = "srv*$SymbolCache*https://msdl.microsoft.com/download/symbols"

# --- 5. Open WPA and print first steps -------------------------------------------------
Write-Host "`nOpening WPA..." -ForegroundColor Cyan
Start-Process -FilePath $wpa -ArgumentList "-i `"$EtlPath`""

if ($meta.TraceType -eq 'Boot') {
    Write-Host @"

=== First steps in WPA (boot trace) ===
 1. Trace > Load Symbols (first time takes several minutes).
 2. Graph Explorer > System Activity > Boot Phases (or Regions of Interest):
    drag to the analysis view and find the LONGEST phase.
 3. Select that phase > right-click > Zoom.
 4. In the zoomed range check: CPU Usage (Sampled), Disk Usage, Processes.
 5. See README.md "WPA walkthrough" for what each pattern means.
"@ -ForegroundColor Green
} else {
    Write-Host @"

=== First steps in WPA (app launch trace) ===
 1. Trace > Load Symbols (first time takes several minutes).
 2. Graph Explorer > System Activity > Marks: drag to the analysis view.
 3. Select from APP_LAUNCH_START to APP_LAUNCH_READY > right-click > Zoom.
 4. In the zoomed range check: CPU Usage (Sampled), CPU Usage (Precise), Disk Usage,
    File I/O - filtered to the app process.
 5. See README.md "WPA walkthrough" for what each pattern means.
"@ -ForegroundColor Green
}
