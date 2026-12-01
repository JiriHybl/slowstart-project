# WPR/WPA Slow Start Toolkit

Scripts for capturing and doing a first-pass analysis of **slow application launch** and **slow Windows boot/logon** with Windows Performance Recorder (WPR) and Windows Performance Analyzer (WPA).

| Script | Run on | Purpose |
|---|---|---|
| `00-Test-Prerequisites.ps1` | Affected PC (and analysis PC) | Checks admin rights, tools, disk space and any running sessions. Changes nothing. |
| `01-Start-AppLaunchTrace.ps1` | Affected PC | Traces one app launch, adds START/READY markers and measures the time. |
| `02-Enable-BootTrace.ps1` | Affected PC | Sets up a boot trace that starts on the next restart. |
| `03-Stop-BootTrace.ps1` | Affected PC, after restart + logon | Saves the boot trace and removes the boot trace configuration. `-Cancel` removes it without saving. |
| `04-Open-TraceInWpa.ps1` | Analysis PC (needs WPA) | Shows the captured metadata, sets the symbol path, opens WPA and prints the first steps. |

All scripts need an **elevated** PowerShell. If needed, run `Set-ExecutionPolicy -Scope Process Bypass` first.

## Requirements
- **Capture:** `wpr.exe` is already in Windows 10/11, so you don't install anything on the affected PC.
- **Analysis:** Install WPA. Either get it from the [Windows ADK](https://learn.microsoft.com/windows-hardware/get-started/adk-install) (select only *Windows Performance Toolkit*), or install *Windows Performance Analyzer* from the Microsoft Store.

## Scenario A – slow app launch
```powershell
.\00-Test-Prerequisites.ps1
# Cold start: restart, log on, wait ~2 min, then:
.\01-Start-AppLaunchTrace.ps1 -AppPath "C:\Path\App.exe" -Label App-Cold
# Press ENTER when the app is fully usable.
# Optional warm start for comparison: close the app and run again with -Label App-Warm
.\04-Open-TraceInWpa.ps1 -EtlPath C:\Traces\App-Cold_<PC>_<time>.etl
```
- Leave out `-AppPath` for Store apps or shortcuts. The script then tells you when to start the app yourself.
- Use `-IncludeRegistry` if you suspect slow policy or registry reads. Use `-FileMode` if the launch takes longer than about 1 minute.

## Scenario B – slow boot / logon
```powershell
.\02-Enable-BootTrace.ps1 -Restart          # use Restart, not Shut down (Fast Startup)
# log on as the affected user, time it, wait ~2 min, then elevated:
.\03-Stop-BootTrace.ps1 -DesktopReadySeconds 95
.\04-Open-TraceInWpa.ps1 -EtlPath C:\Traces\Boot_<PC>_<time>.etl
```

## Copying traces to the analysis PC
Copy these together:
- `<name>.etl`
- `<name>.json`
- the `<name>.etl.NGENPDB` folder, if it exists (it holds .NET symbols)

Traces can contain file paths, user names and command lines, so handle them as confidential.

## WPA walkthrough (first look)
1. **Load symbols:** *Trace → Load Symbols*. The script sets the Microsoft symbol server. The first load is slow.
2. **Focus on the right time window:**
   - **App:** *System Activity → Marks*. Select the span between `APP_LAUNCH_START` and `APP_LAUNCH_READY`, then right-click → *Zoom*.
   - **Boot:** *System Activity → Boot Phases* (or *Regions of Interest*). Find the longest phase.
3. **Decide what kind of wait it is.** Within the zoomed range, check:

| Graph (Graph Explorer) | What to look for | Typical meaning |
|---|---|---|
| *Computation → CPU Usage (Sampled)* | App process uses about 1 core the whole time | CPU-bound: expand Stack to find hot functions or modules |
| *Computation → CPU Usage (Sampled)* | `MsMpEng.exe` or another security agent is high during launch | AV/EDR scanning: review exclusions with the security team |
| *Storage → Disk Usage* | Disk at 100%, long I/O times | Disk-bound: sort by *IO Time*, look at Path. Is it an HDD or a full disk? |
| *Storage → File I/O* | Many opens or reads, long durations | Profile, OneDrive/redirected folders, network paths |
| *Computation → CPU Usage (Precise)* | Low CPU and low disk, but time still passes | Waiting on network, locks or other processes. Use *Waits*: group by *Readying Process* |
| *Memory → Hard Faults* | Many faults on DLLs | Cold-start cost: compare with warm start |
| *System Activity → Processes* | Long gaps, many child processes, scripts | Logon scripts, startup apps, Intune/GPO processing (boot) |

4. **Compare against a good machine** or a warm start. The difference is usually more informative than either trace alone.

## Contributing

This project follows the Microsoft Open Source contribution model. See [CONTRIBUTING.md](CONTRIBUTING.md) and [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).

## Security

Please report vulnerabilities according to [SECURITY.md](SECURITY.md), not via public issues.

## License

Licensed under the [MIT License](LICENSE).
