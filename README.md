# Windows System Cleanup Script

A PowerShell script that safely cleans temporary files and cache across
Windows, browsers, and common apps — without ever touching your cookies
or saved logins.

## What it cleans

- **Windows**: `%TEMP%`, `Windows\Temp`, Prefetch, Windows Update cache,
  Recycle Bin, Windows Error Reporting, memory dumps, thumbnail cache,
  font cache, DNS cache, Delivery Optimization cache, CBS/Panther logs,
  Windows Event Logs, Microsoft Store cache
- **GPU shader cache**: NVIDIA (DXCache, GLCache, NV_Cache, ComputeCache),
  AMD (DxCache, GLCache), Intel Shader Cache
- **Browsers**: Chrome, Edge, Firefox — cache only (`Cache`, `Code Cache`,
  `GPUCache`, `cache2`). Cookies, Login Data, Web Data, Network, and
  session files are explicitly protected and never deleted
- **Apps**: Discord, Spotify, VS Code, Steam (HTML cache only — not your
  games), Epic Games Launcher, EA App/Origin, Battle.net, Ubisoft Connect,
  OBS Studio logs (older than 7 days)
- **Dev tools**: npm, pip, and Cargo registry caches (only if installed)

## Optional advanced fixes (disabled by default)

These are gated behind variables at the top of the script — each one
starts as `$false` and must be manually changed to `$true` to run:

| Switch | What it does | Risk |
|---|---|---|
| `$CleanWindowsOld` | Removes `C:\Windows.old` | You lose the ability to roll back to your previous Windows version |
| `$CleanOldDrivers` | Removes superseded driver packages from DriverStore | You lose driver rollback options in Device Manager |
| `$CleanRestorePoints` | Deletes old System Restore points, keeps the latest | You lose older restore points as a safety net |
| `$FixCS2FullscreenBlur` | Disables Fullscreen Optimizations + sets High DPI override for `cs2.exe` | Minimal — fully reversible per-app compatibility flag |
| `$DisableHAGS` | Disables Hardware-accelerated GPU Scheduling system-wide | Low risk, but affects all games/apps. Requires a reboot |

The `$FixCS2FullscreenBlur` switch addresses a known Windows 11 issue
(especially on 24H2) where fullscreen games render blurry at non-native
resolutions because Windows handles scaling instead of the GPU driver.

## Safety

- Cookies, saved passwords, and login sessions are **never** touched —
  the script explicitly skips `Cookies`, `Login Data`, `Web Data`,
  `Network`, `cookies.sqlite`, `key4.db`, and session-store files even
  inside the cache folders it cleans
- Files currently in use are skipped automatically — no errors halt
  the script
- Risky operations are off by default and require manually editing a
  variable at the top of the script before they will run
- Browsers are **not** force-closed; cleaning their cache folders while
  they're running is safe and doesn't affect logins

## Usage

1. Open PowerShell **as Administrator**
2. If you get an execution policy error, run:
   ```powershell
   Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
   ```
3. Navigate to the script's folder and run it:
   ```powershell
   cd C:\path\to\script
   .\System-Cleanup.ps1
   ```

A detailed report (space freed per category) is printed in the console
and saved to your Desktop as `Cleanup-Report-yyyy-MM-dd_HH-mm.txt` after
each run.

## Enabling an optional switch

1. Open `System-Cleanup.ps1` in Notepad (or any text editor)
2. Find the switch you want, e.g.:
   ```powershell
   $FixCS2FullscreenBlur = $false
   ```
3. Change it to:
   ```powershell
   $FixCS2FullscreenBlur = $true
   ```
4. Save the file and run the script again as Administrator

## Requirements

- Windows 10 or 11
- PowerShell (must be run as Administrator)

## Disclaimer

This script modifies system files, caches, and (optionally) the registry.
While every category is designed to be safe and reversible, you should
review the script before running it and use the optional risky switches
at your own discretion.
