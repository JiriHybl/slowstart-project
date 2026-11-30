<#
.SYNOPSIS
    Checks that this machine is ready to capture and analyze WPR traces.

.DESCRIPTION
    Run this FIRST on the machine you want to trace. It does not change anything,
    it only reports. Checks:
      1. Running as Administrator (WPR needs admin rights to start kernel tracing)
      2. wpr.exe is available (built into Windows 10/11 - capture works without installing anything)
      3. Windows Performance Analyzer (wpa.exe) - needed only for ANALYSIS.
         You can capture on the affected PC and analyze on your own admin workstation.
      4. Free disk space in the trace folder (traces are typically 200 MB - 2 GB)
      5. No other WPR recording / boot trace already running

    How to install the Windows Performance Toolkit (on the ANALYSIS machine):
      - Download the Windows ADK: https://learn.microsoft.com/windows-hardware/get-started/adk-install
      - In the setup wizard select ONLY "Windows Performance Toolkit"
      - Silent alternative:  adksetup.exe /features OptionId.WindowsPerformanceToolkit /quiet
      - WPA alone is also available from the Microsoft Store ("Windows Performance Analyzer").

.PARAMETER OutputFolder
    Folder where traces will be stored. Default C:\Traces.

.EXAMPLE
    .\00-Test-Prerequisites.ps1
#>
[CmdletBinding()]
param(
    [string]$OutputFolder = 'C:\Traces'
)

# Small helper so every check prints in the same format: [ OK ] / [WARN] / [FAIL]
function Write-Check {
    param([string]$Status, [string]$Message)
    $color = switch ($Status) { 'OK' { 'Green' } 'WARN' { 'Yellow' } default { 'Red' } }
    Write-Host ("[{0,-4}] {1}" -f $Status, $Message) -ForegroundColor $color
}

Write-Host "`n=== WPR / WPA prerequisite check on $env:COMPUTERNAME ===`n"

# --- 1. Administrator check -----------------------------------------------------
# WindowsPrincipal tells us whether the current token is elevated (Run as administrator).
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if ($isAdmin) { Write-Check OK 'Running elevated (Administrator).' }
else          { Write-Check FAIL 'NOT elevated. Re-open PowerShell with "Run as administrator".' }

# --- 2. OS version ---------------------------------------------------------------
$os = Get-CimInstance Win32_OperatingSystem
Write-Check OK ("OS: {0} build {1}" -f $os.Caption, $os.BuildNumber)

# --- 3. wpr.exe (capture tool, inbox in Windows 10/11) ---------------------------
$wpr = Get-Command wpr.exe -ErrorAction SilentlyContinue
if ($wpr) { Write-Check OK "wpr.exe found: $($wpr.Source)" }
else      { Write-Check FAIL 'wpr.exe not found. Install Windows Performance Toolkit from the ADK.' }

# --- 4. wpa.exe (analysis tool, from Windows ADK or Microsoft Store) -------------
# Default ADK install location. Get-Command also covers the case where it is in PATH
# or WPA was installed from the Microsoft Store (app execution alias).
$wpaPath = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\Windows Performance Toolkit\wpa.exe'
if ((Get-Command wpa.exe -ErrorAction SilentlyContinue) -or (Test-Path $wpaPath)) {
    Write-Check OK 'wpa.exe found (analysis possible on this machine).'
} else {
    Write-Check WARN 'wpa.exe not found. Capture still works; analyze the .etl on a machine with WPA installed.'
}

# --- 5. Free disk space in the trace folder --------------------------------------
# We look at the drive the trace folder lives on (e.g. 'C').
$driveLetter = (Split-Path -Path $OutputFolder -Qualifier).TrimEnd(':')
$freeGB = [math]::Round((Get-PSDrive -Name $driveLetter).Free / 1GB, 1)
if ($freeGB -ge 5) { Write-Check OK "Free space on ${driveLetter}: $freeGB GB." }
else               { Write-Check WARN "Only $freeGB GB free on ${driveLetter}: - a verbose/boot trace can need several GB." }

# --- 6. Is something already recording? ------------------------------------------
# Only one WPR session can run at a time. 'wpr -status' prints "WPR is not recording"
# when idle. Boot traces configured with -addboot are reported after the reboot.
if ($wpr) {
    $status = (& wpr.exe -status 2>&1) -join ' '
    if ($status -match 'not recording') { Write-Check OK 'No WPR recording currently running.' }
    else { Write-Check WARN "A WPR recording seems to be active. Stop it ('wpr -stop x.etl') or cancel it ('wpr -cancel') first.`n       $status" }
}

Write-Host "`nDone. Fix any [FAIL] items before running the capture scripts.`n"
