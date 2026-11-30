<#
.SYNOPSIS
    Stops the boot trace armed by 02-Enable-BootTrace.ps1 and saves it as an .etl file.

.DESCRIPTION
    'wpr -boottrace -stopboot <file>' does three things:
      - stops the recording that Windows started during boot,
      - merges all temporary files into one .etl,
      - REMOVES the AutoLogger configuration, so the next boot is not traced again.

    Run it about 2 minutes after the desktop appeared, from an ELEVATED PowerShell.

    With -Cancel the configuration is removed and nothing is saved
    ('wpr -boottrace -cancelboot'). Use this if you armed the trace by mistake.

.PARAMETER OutputFolder
    Folder where the final .etl and .json are saved. Default C:\Traces.

.PARAMETER Label
    Short name used in the file name. Default "Boot".

.PARAMETER DesktopReadySeconds
    Optional. Your stopwatch measurement (power button / restart -> usable desktop).
    Stored in the metadata so you can compare it with what the trace says.

.PARAMETER Cancel
    Remove the boot trace configuration without saving anything.

.EXAMPLE
    .\03-Stop-BootTrace.ps1 -DesktopReadySeconds 95

.EXAMPLE
    .\03-Stop-BootTrace.ps1 -Cancel
#>
[CmdletBinding()]
param(
    [string]$OutputFolder = 'C:\Traces',
    [string]$Label = 'Boot',
    [double]$DesktopReadySeconds,
    [switch]$Cancel
)

$ErrorActionPreference = 'Stop'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { throw 'Run this script from an elevated PowerShell (Run as administrator).' }

# --- Cancel path ---------------------------------------------------------------------
if ($Cancel) {
    & wpr.exe -boottrace -cancelboot
    Write-Host 'Boot trace configuration removed. Nothing was saved.' -ForegroundColor Yellow
    return
}

# --- Stop and save -------------------------------------------------------------------
New-Item -ItemType Directory -Path $OutputFolder -Force | Out-Null
$stamp    = Get-Date -Format 'yyyyMMdd-HHmmss'
$baseName = '{0}_{1}_{2}' -f $Label, $env:COMPUTERNAME, $stamp
$etlPath  = Join-Path $OutputFolder "$baseName.etl"
$jsonPath = Join-Path $OutputFolder "$baseName.json"

Write-Host "`nStopping boot trace and merging files (can take several minutes)..." -ForegroundColor Cyan
& wpr.exe -boottrace -stopboot $etlPath "$Label trace"
if ($LASTEXITCODE -ne 0) { throw "wpr -stopboot failed with exit code $LASTEXITCODE" }

# -stopboot only saves a file if the boot session was actually running (i.e. after a reboot).
# If you run it before restarting, it just removes the configuration.
if (-not (Test-Path $etlPath)) {
    throw "No trace file was created. Did the computer restart after 02-Enable-BootTrace.ps1? The configuration has now been removed - arm it again."
}

# --- Metadata --------------------------------------------------------------------------
$os    = Get-CimInstance Win32_OperatingSystem
$cpu   = Get-CimInstance Win32_Processor | Select-Object -First 1
$armed = $null
$armedFile = Join-Path $OutputFolder 'boottrace-armed.json'
if (Test-Path $armedFile) { $armed = Get-Content $armedFile -Raw | ConvertFrom-Json }

# Fast Startup state (HiberbootEnabled=1 means "Shut down" is really a hibernate).
$hiberboot = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -ErrorAction SilentlyContinue).HiberbootEnabled

$meta = [ordered]@{
    TraceType            = 'Boot'
    Label                = $Label
    Computer             = $env:COMPUTERNAME
    StoppedBy            = "$env:USERDOMAIN\$env:USERNAME"
    OS                   = "$($os.Caption) build $($os.BuildNumber)"
    CPU                  = $cpu.Name
    RAM_GB               = [math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
    Disks                = Get-PhysicalDisk -ErrorAction SilentlyContinue | Select-Object FriendlyName, MediaType, BusType
    LastBootUpTime       = $os.LastBootUpTime.ToString('o')
    StoppedAt            = (Get-Date).ToString('o')
    FastStartupEnabled   = ($hiberboot -eq 1)
    DesktopReadySeconds  = $DesktopReadySeconds
    WprProfiles          = $armed.WprProfiles
    EtlFile              = $etlPath
}
$meta | ConvertTo-Json -Depth 4 | Set-Content -Path $jsonPath -Encoding UTF8
Remove-Item $armedFile -ErrorAction SilentlyContinue

Write-Host "`nDone." -ForegroundColor Green
Write-Host "  Trace    : $etlPath"
Write-Host "  Metadata : $jsonPath"
Write-Host "`nNext (on the analysis PC): .\04-Open-TraceInWpa.ps1 -EtlPath '$etlPath'`n"
