<#
.SYNOPSIS
    Arms a WPR boot trace (Windows slow start / slow logon). Recording begins at the NEXT boot.

.DESCRIPTION
    A boot trace cannot be started "now" - Windows itself must start the recording
    very early during boot. WPR does this by writing an AutoLogger configuration to
    the registry ('wpr -boottrace -addboot'). On the next restart Windows starts recording
    automatically and keeps recording through logon until you stop it with
    03-Stop-BootTrace.ps1.

    Full procedure:
      1. Run this script (elevated).
      2. Restart the computer (use -Restart, or restart manually).
         Use RESTART, not Shut down: with Fast Startup enabled, "Shut down" + power on
         is a hibernate resume, not a real boot, and gives a different trace.
      3. Log on as the affected user, exactly as they normally do.
      4. Note (stopwatch / phone) when the desktop becomes really usable.
      5. Wait about 2 minutes after the desktop appears (to capture post-logon activity:
         startup apps, Intune/GPO processing, OneDrive, Teams, etc.).
      6. Open an ELEVATED PowerShell and run 03-Stop-BootTrace.ps1.
         (If the affected user is not an admin, use "Run as different user" with an admin
         account - the trace is system-wide, so it still contains the user's logon.)

    Recording is done in file mode (written to disk continuously), because a boot +
    logon can easily take several minutes. Make sure the drive has several GB free.

.PARAMETER OutputFolder
    Folder for temporary recording files. Default C:\Traces.

.PARAMETER IncludeRegistry
    Adds the Registry profile (helpful for slow Group Policy / Intune policy processing).

.PARAMETER Restart
    Restart the computer automatically 15 seconds after arming the trace.

.EXAMPLE
    .\02-Enable-BootTrace.ps1 -Restart
#>
[CmdletBinding()]
param(
    [string]$OutputFolder = 'C:\Traces',
    [switch]$IncludeRegistry,
    [switch]$Restart
)

$ErrorActionPreference = 'Stop'

# --- Pre-flight ----------------------------------------------------------------------
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { throw 'Run this script from an elevated PowerShell (Run as administrator).' }

New-Item -ItemType Directory -Path $OutputFolder -Force | Out-Null
$tempFolder = Join-Path $OutputFolder 'BootTemp'
New-Item -ItemType Directory -Path $tempFolder -Force | Out-Null

# --- Build the command -----------------------------------------------------------------
# Same profiles as the app-launch trace. GeneralProfile also enables the boot/logon
# phase information that WPA shows under "System Activity > Boot Phases" / "Regions of Interest".
$profiles = @('GeneralProfile', 'CPU', 'DiskIO', 'FileIO')
if ($IncludeRegistry) { $profiles += 'Registry' }

# Syntax: wpr -boottrace -addboot P1 -addboot P2 ... -filemode -recordtempto <folder>
$wprArgs = @('-boottrace')
foreach ($p in $profiles) { $wprArgs += '-addboot'; $wprArgs += $p }
$wprArgs += '-filemode'
$wprArgs += '-recordtempto'; $wprArgs += $tempFolder

Write-Host "`nArming boot trace: wpr $($wprArgs -join ' ')" -ForegroundColor Cyan
& wpr.exe @wprArgs
if ($LASTEXITCODE -ne 0) { throw "wpr -addboot failed with exit code $LASTEXITCODE" }

# Remember when/how it was armed (03-Stop-BootTrace.ps1 copies this into the metadata).
[ordered]@{
    ArmedAt     = (Get-Date).ToString('o')
    ArmedBy     = "$env:USERDOMAIN\$env:USERNAME"
    WprProfiles = $profiles
    TempFolder  = $tempFolder
} | ConvertTo-Json | Set-Content -Path (Join-Path $OutputFolder 'boottrace-armed.json') -Encoding UTF8

Write-Host @"

Boot trace is ARMED. Nothing is recorded yet.

  1. RESTART the computer (Restart, not Shut down).
  2. Log on as the affected user and note when the desktop is usable.
  3. Wait ~2 minutes.
  4. Run (elevated):  .\03-Stop-BootTrace.ps1 -DesktopReadySeconds <your stopwatch value>

  Changed your mind?  .\03-Stop-BootTrace.ps1 -Cancel   (removes the configuration)
"@ -ForegroundColor Green

if ($Restart) {
    Write-Host 'Restarting in 15 seconds... (Ctrl+C to abort, the trace stays armed)' -ForegroundColor Yellow
    Start-Sleep -Seconds 15
    Restart-Computer -Force
}
