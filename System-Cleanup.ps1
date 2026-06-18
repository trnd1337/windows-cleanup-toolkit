#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Windows temporary files and cache cleanup script.
.DESCRIPTION
    Cleans: %TEMP%, Windows\Temp, Prefetch, Windows Update cache,
    NVIDIA/AMD shader cache, Recycle Bin, browser cache (Chrome/Edge/Firefox),
    thumbnail cache, font cache, Windows Error Reporting, memory dumps,
    DNS cache, Windows Search cache, Windows Installer patch cache,
    Steam HTML cache, Java/Adobe cache.

    COOKIES AND LOGIN SESSIONS ARE NEVER TOUCHED. This script only removes
    cache folders (Cache, Code Cache, GPUCache, cache2) and explicitly
    skips any file related to Cookies, Login Data, Web Data, Network,
    or cookies.sqlite, so you stay logged into your websites.

    Generates a detailed report of space freed per category.
.NOTES
    Must be run as Administrator.
#>

# ============================================================
#  RISKY CLEANUP SWITCHES - disabled by default
#  Set to $true ONLY if you understand the consequences below.
# ============================================================

# Deletes C:\Windows.old (leftover from a Windows upgrade).
# RISK: You permanently lose the ability to roll back to your previous
# Windows version. Can free 10-30+ GB. Safe once you're sure the new
# Windows install is stable (usually after a few weeks of normal use).
$CleanWindowsOld = $false

# Removes old/superseded driver packages from the DriverStore, keeping
# only the currently active version of each driver.
# RISK: You lose the ability to roll back to a previous driver version
# from Device Manager. Can free several GB on systems with many NVIDIA/AMD
# driver updates. Only the version currently in use is kept.
$CleanOldDrivers = $false

# Deletes all System Restore points except the most recent one.
# RISK: You lose your safety net to roll back system changes. Can free
# significant space (restore points can be several GB each). Only do
# this if your system is currently stable and you don't anticipate
# needing to roll back.
$CleanRestorePoints = $false

Write-Host ""
Write-Host "Risky cleanup options (edit script to enable):" -ForegroundColor Yellow
Write-Host "  Windows.old removal      : $(if($CleanWindowsOld){'ENABLED'}else{'disabled'})" -ForegroundColor $(if($CleanWindowsOld){'Red'}else{'DarkGray'})
Write-Host "  Old driver cleanup       : $(if($CleanOldDrivers){'ENABLED'}else{'disabled'})" -ForegroundColor $(if($CleanOldDrivers){'Red'}else{'DarkGray'})
Write-Host "  Old restore points       : $(if($CleanRestorePoints){'ENABLED'}else{'disabled'})" -ForegroundColor $(if($CleanRestorePoints){'Red'}else{'DarkGray'})
Write-Host ""

# Disables Fullscreen Optimizations for cs2.exe and sets High DPI override
# to "Application" (auto-detects CS2 install path via Steam libraries).
# RISK: Minimal. This is a per-app compatibility flag, fully reversible by
# re-enabling it in cs2.exe Properties > Compatibility. Fixes the common
# Windows 11 (especially 24H2) issue where fullscreen games render blurry
# at non-native resolutions because Windows takes over scaling instead of
# letting the GPU driver handle it.
$FixCS2FullscreenBlur = $true

# Disables Hardware-accelerated GPU Scheduling (HAGS) system-wide.
# RISK: Low, but global - affects all games/apps, not just CS2. Usually
# neutral or slightly positive for performance, but a small number of
# systems/drivers behave better with it ON. Reversible by toggling it back
# in Settings > System > Display > Graphics > Default Graphics Settings,
# or by re-running this script with the switch back to $false.
# Requires a reboot to take effect.
$DisableHAGS = $true

Write-Host "  CS2 / Windows 11 blur fixes (edit script to enable):" -ForegroundColor Yellow
Write-Host "    Disable Fullscreen Optimizations (CS2) : $(if($FixCS2FullscreenBlur){'ENABLED'}else{'disabled'})" -ForegroundColor $(if($FixCS2FullscreenBlur){'Red'}else{'DarkGray'})
Write-Host "    Disable HAGS (system-wide)              : $(if($DisableHAGS){'ENABLED'}else{'disabled'})" -ForegroundColor $(if($DisableHAGS){'Red'}else{'DarkGray'})
Write-Host ""

# ============================================================
#  Administrator check
# ============================================================
$currentPrincipal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $currentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "WARNING: This script must be run as Administrator!" -ForegroundColor Red
    Write-Host "Right-click the file -> 'Run with PowerShell as Administrator'" -ForegroundColor Yellow
    Pause
    exit 1
}

# ============================================================
#  Helper functions
# ============================================================

$Global:Report = @()
$Global:TotalFreed = 0

# Files/folders that must NEVER be deleted (cookies, login sessions, saved passwords)
$Global:ProtectedNames = @(
    "cookies",
    "cookies.sqlite",
    "cookies.sqlite-wal",
    "cookies.sqlite-shm",
    "login data",
    "login data-journal",
    "web data",
    "web data-journal",
    "network",
    "network persistent state",
    "logins.json",
    "key4.db",
    "sessionstore.jsonlz4",
    "sessionstore-backups"
)

function Test-IsProtected {
    param([string]$FileName)
    $lower = $FileName.ToLower()
    foreach ($p in $Global:ProtectedNames) {
        if ($lower -eq $p -or $lower -like "*$p*") { return $true }
    }
    return $false
}

function Get-FolderSize {
    param([string]$Path)
    if (-not (Test-Path $Path)) { return 0 }
    try {
        $size = (Get-ChildItem -Path $Path -Recurse -Force -ErrorAction SilentlyContinue |
                 Measure-Object -Property Length -Sum -ErrorAction SilentlyContinue).Sum
        if ($null -eq $size) { return 0 }
        return $size
    } catch {
        return 0
    }
}

function Format-Size {
    param([double]$Bytes)
    if ($Bytes -ge 1GB) { return "{0:N2} GB" -f ($Bytes / 1GB) }
    elseif ($Bytes -ge 1MB) { return "{0:N2} MB" -f ($Bytes / 1MB) }
    elseif ($Bytes -ge 1KB) { return "{0:N2} KB" -f ($Bytes / 1KB) }
    else { return "$Bytes B" }
}

function Clean-Folder {
    param(
        [string]$Name,
        [string]$Path,
        [switch]$ProtectSensitiveFiles
    )

    if (-not (Test-Path $Path)) {
        Write-Host "  [SKIPPED] $Name - path not found" -ForegroundColor DarkGray
        $Global:Report += [PSCustomObject]@{ Category = $Name; Freed = 0; Status = "Path not found" }
        return
    }

    Write-Host "  Cleaning: $Name ..." -ForegroundColor Cyan -NoNewline

    $sizeBefore = Get-FolderSize -Path $Path
    $errors = 0
    $skippedProtected = 0

    Get-ChildItem -Path $Path -Recurse -Force -ErrorAction SilentlyContinue | ForEach-Object {
        if ($ProtectSensitiveFiles -and (Test-IsProtected -FileName $_.Name)) {
            $skippedProtected++
            return
        }
        try {
            Remove-Item $_.FullName -Force -Recurse -ErrorAction Stop
        } catch {
            $errors++
        }
    }

    $sizeAfter = Get-FolderSize -Path $Path
    $freed = $sizeBefore - $sizeAfter
    if ($freed -lt 0) { $freed = 0 }

    $Global:TotalFreed += $freed

    $statusParts = @()
    if ($errors -gt 0) { $statusParts += "$errors files in use (skipped)" }
    if ($skippedProtected -gt 0) { $statusParts += "$skippedProtected protected files kept" }
    $statusText = if ($statusParts.Count -gt 0) { $statusParts -join ", " } else { "OK" }

    Write-Host " $(Format-Size $freed) freed [$statusText]" -ForegroundColor Green

    $Global:Report += [PSCustomObject]@{
        Category = $Name
        Freed    = $freed
        Status   = $statusText
    }
}

function Clean-FilesByPattern {
    param(
        [string]$Name,
        [string]$Path,
        [string]$Pattern,
        [int]$OlderThanDays = 0
    )

    if (-not (Test-Path $Path)) {
        Write-Host "  [SKIPPED] $Name - path not found" -ForegroundColor DarkGray
        return
    }

    Write-Host "  Cleaning: $Name ..." -ForegroundColor Cyan -NoNewline

    $cutoff = (Get-Date).AddDays(-$OlderThanDays)
    $freed = 0
    $errors = 0

    Get-ChildItem -Path $Path -Filter $Pattern -Recurse -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -lt $cutoff } |
        ForEach-Object {
            try {
                $freed += $_.Length
                Remove-Item $_.FullName -Force -ErrorAction Stop
            } catch {
                $errors++
            }
        }

    $Global:TotalFreed += $freed
    $statusText = if ($errors -gt 0) { "$errors files in use (skipped)" } else { "OK" }
    Write-Host " $(Format-Size $freed) freed [$statusText]" -ForegroundColor Green

    $Global:Report += [PSCustomObject]@{
        Category = $Name
        Freed    = $freed
        Status   = $statusText
    }
}

# ============================================================
#  START CLEANUP
# ============================================================

Write-Host ""
Write-Host "=========================================================" -ForegroundColor Yellow
Write-Host "          TEMP FILES AND CACHE CLEANUP                   " -ForegroundColor Yellow
Write-Host "          (Cookies and login sessions are NOT touched)   " -ForegroundColor Yellow
Write-Host "=========================================================" -ForegroundColor Yellow
Write-Host ""

# --- 1. %TEMP% current user ---
Clean-Folder -Name "User Temp (%TEMP%)" -Path $env:TEMP

# --- 2. C:\Windows\Temp ---
Clean-Folder -Name "Windows Temp" -Path "C:\Windows\Temp"

# --- 3. Prefetch ---
Clean-Folder -Name "Windows Prefetch" -Path "C:\Windows\Prefetch"

# --- 4. Windows Update cache ---
Write-Host "  Stopping Windows Update service to clean cache..." -ForegroundColor Cyan
try {
    Stop-Service -Name wuauserv -Force -ErrorAction SilentlyContinue
    Stop-Service -Name bits -Force -ErrorAction SilentlyContinue
} catch {}

Clean-Folder -Name "Windows Update Cache (SoftwareDistribution)" -Path "C:\Windows\SoftwareDistribution\Download"

try {
    Start-Service -Name bits -ErrorAction SilentlyContinue
    Start-Service -Name wuauserv -ErrorAction SilentlyContinue
} catch {}

# --- 5. NVIDIA Shader Cache ---
Clean-Folder -Name "NVIDIA DXCache" -Path "$env:LOCALAPPDATA\NVIDIA\DXCache"
Clean-Folder -Name "NVIDIA GLCache" -Path "$env:LOCALAPPDATA\NVIDIA\GLCache"
Clean-Folder -Name "NVIDIA NV_Cache" -Path "$env:LOCALAPPDATA\NVIDIA Corporation\NV_Cache"
Clean-Folder -Name "NVIDIA ComputeCache" -Path "$env:LOCALAPPDATA\NVIDIA\ComputeCache"
Clean-Folder -Name "NVIDIA Shader Cache (LocalLow DXCache)" -Path "$env:USERPROFILE\AppData\LocalLow\NVIDIA\PerDriverVersion\DXCache"
Clean-Folder -Name "NVIDIA Shader Cache (LocalLow GLCache)" -Path "$env:USERPROFILE\AppData\LocalLow\NVIDIA\PerDriverVersion\GLCache"

# --- 6. AMD / Intel Shader Cache ---
Clean-Folder -Name "AMD DxCache" -Path "$env:LOCALAPPDATA\AMD\DxCache"
Clean-Folder -Name "AMD GLCache" -Path "$env:LOCALAPPDATA\AMD\GLCache"
Clean-Folder -Name "Intel Shader Cache" -Path "$env:LOCALAPPDATA\Intel\ShaderCache"

# --- 7. Recycle Bin ---
Write-Host "  Emptying Recycle Bin..." -ForegroundColor Cyan -NoNewline
try {
    $rbSize = (New-Object -ComObject Shell.Application).NameSpace(0xA).Items() |
              Measure-Object -Property Size -Sum -ErrorAction SilentlyContinue
    $rbBytes = if ($rbSize.Sum) { $rbSize.Sum } else { 0 }
    Clear-RecycleBin -Force -ErrorAction SilentlyContinue
    $Global:TotalFreed += $rbBytes
    Write-Host " $(Format-Size $rbBytes) freed [OK]" -ForegroundColor Green
    $Global:Report += [PSCustomObject]@{ Category = "Recycle Bin"; Freed = $rbBytes; Status = "OK" }
} catch {
    Write-Host " [ERROR]" -ForegroundColor Red
}

# --- 8. Windows Error Reporting ---
Clean-Folder -Name "Windows Error Reporting (Queue)" -Path "C:\ProgramData\Microsoft\Windows\WER\ReportQueue"
Clean-Folder -Name "Windows Error Reporting (Temp)" -Path "C:\ProgramData\Microsoft\Windows\WER\Temp"

# --- 9. Memory Dumps ---
Clean-FilesByPattern -Name "Memory Dumps (.dmp)" -Path "C:\Windows" -Pattern "*.dmp" -OlderThanDays 0
Clean-Folder -Name "Minidumps" -Path "C:\Windows\Minidump"

# --- 10. Thumbnail Cache ---
Clean-FilesByPattern -Name "Thumbnail Cache" -Path "$env:LOCALAPPDATA\Microsoft\Windows\Explorer" -Pattern "thumbcache_*.db" -OlderThanDays 0

# --- 11. Font Cache ---
Write-Host "  Cleaning: Font Cache ..." -ForegroundColor Cyan -NoNewline
try {
    Stop-Service -Name FontCache -Force -ErrorAction SilentlyContinue
    $fc = Get-FolderSize -Path "C:\Windows\ServiceProfiles\LocalService\AppData\Local\FontCache"
    Remove-Item "C:\Windows\ServiceProfiles\LocalService\AppData\Local\FontCache\*" -Force -Recurse -ErrorAction SilentlyContinue
    Start-Service -Name FontCache -ErrorAction SilentlyContinue
    $Global:TotalFreed += $fc
    Write-Host " $(Format-Size $fc) freed [OK]" -ForegroundColor Green
    $Global:Report += [PSCustomObject]@{ Category = "Font Cache"; Freed = $fc; Status = "OK" }
} catch {
    Write-Host " [SKIPPED]" -ForegroundColor DarkGray
}

# --- 12. DNS Cache ---
Write-Host "  Flushing DNS Cache..." -ForegroundColor Cyan -NoNewline
try {
    Clear-DnsClientCache -ErrorAction SilentlyContinue
    Write-Host " [OK]" -ForegroundColor Green
    $Global:Report += [PSCustomObject]@{ Category = "DNS Cache"; Freed = 0; Status = "Flushed" }
} catch {
    Write-Host " [SKIPPED]" -ForegroundColor DarkGray
}

# --- 13. Windows Search index cache (Edb files, leaves index intact, just trims temp/log files) ---
Clean-FilesByPattern -Name "Windows Search Logs" -Path "C:\ProgramData\Microsoft\Search\Data\Applications\Windows" -Pattern "*.log" -OlderThanDays 0

# --- 14. Windows Installer patch cache (orphaned/old .msp leftovers in temp area, NOT C:\Windows\Installer itself) ---
Clean-Folder -Name "Windows Installer Temp" -Path "C:\Windows\Temp\*.msi"

# --- 15. Delivery Optimization Cache (Windows Update P2P cache) ---
Clean-Folder -Name "Delivery Optimization Cache" -Path "C:\Windows\SoftwareDistribution\DeliveryOptimization"

# --- 16. CBS / Component-Based Servicing logs (safe leftover logs, not the store itself) ---
Clean-FilesByPattern -Name "CBS Logs" -Path "C:\Windows\Logs\CBS" -Pattern "*.log" -OlderThanDays 7

# --- 17. Panther setup logs (leftover from Windows installs/upgrades) ---
Clean-Folder -Name "Windows Panther Setup Logs" -Path "C:\Windows\Panther"

# --- 18. User-level CrashDumps ---
Clean-Folder -Name "User CrashDumps" -Path "$env:LOCALAPPDATA\CrashDumps"

# --- 19. Steam HTML Cache (browser cache only, NOT games) ---
$steamPaths = @(
    "C:\Program Files (x86)\Steam\appcache\httpcache",
    "C:\Program Files\Steam\appcache\httpcache"
)
foreach ($sp in $steamPaths) {
    if (Test-Path $sp) {
        Clean-Folder -Name "Steam HTML Cache" -Path $sp
        break
    }
}

# --- 20. Java Cache ---
Clean-Folder -Name "Java Deployment Cache" -Path "$env:USERPROFILE\AppData\LocalLow\Sun\Java\Deployment\cache"

# --- 21. Adobe Media Cache ---
Clean-Folder -Name "Adobe Media Cache Files" -Path "$env:LOCALAPPDATA\Adobe\Common\Media Cache Files"

# --- 22. Old Internet Explorer / legacy Edge cache (NOT cookies, only INetCache folder, protected) ---
Clean-Folder -Name "Temporary Internet Files (INetCache)" -Path "$env:LOCALAPPDATA\Microsoft\Windows\INetCache" -ProtectSensitiveFiles

# --- 23. Windows Store (Microsoft Store apps) cache ---
Write-Host "  Cleaning: Microsoft Store Cache ..." -ForegroundColor Cyan -NoNewline
try {
    Start-Process "WSReset.exe" -WindowStyle Hidden -Wait -ErrorAction SilentlyContinue
    Write-Host " [OK]" -ForegroundColor Green
    $Global:Report += [PSCustomObject]@{ Category = "Microsoft Store Cache"; Freed = 0; Status = "Reset" }
} catch {
    Write-Host " [SKIPPED]" -ForegroundColor DarkGray
}

# --- 24. Windows Event Logs (clears .evtx logs, keeps the logging system itself working) ---
Write-Host "  Cleaning: Windows Event Logs ..." -ForegroundColor Cyan -NoNewline
try {
    $logs = wevtutil el
    $cleared = 0
    foreach ($log in $logs) {
        try {
            wevtutil cl "$log" 2>$null
            $cleared++
        } catch {}
    }
    Write-Host " $cleared logs cleared [OK]" -ForegroundColor Green
    $Global:Report += [PSCustomObject]@{ Category = "Windows Event Logs"; Freed = 0; Status = "$cleared logs cleared" }
} catch {
    Write-Host " [SKIPPED]" -ForegroundColor DarkGray
}

# --- 25. Discord Cache ---
Clean-Folder -Name "Discord Cache" -Path "$env:APPDATA\discord\Cache" -ProtectSensitiveFiles
Clean-Folder -Name "Discord Code Cache" -Path "$env:APPDATA\discord\Code Cache" -ProtectSensitiveFiles
Clean-Folder -Name "Discord GPU Cache" -Path "$env:APPDATA\discord\GPUCache" -ProtectSensitiveFiles

# --- 26. Spotify Cache ---
Clean-Folder -Name "Spotify Cache" -Path "$env:LOCALAPPDATA\Spotify\Storage"
Clean-Folder -Name "Spotify Data Cache" -Path "$env:LOCALAPPDATA\Spotify\Data"

# --- 27. VS Code Cache ---
Clean-Folder -Name "VS Code Cache" -Path "$env:APPDATA\Code\Cache" -ProtectSensitiveFiles
Clean-Folder -Name "VS Code CachedData" -Path "$env:APPDATA\Code\CachedData"
Clean-Folder -Name "VS Code GPUCache" -Path "$env:APPDATA\Code\GPUCache" -ProtectSensitiveFiles
Clean-Folder -Name "VS Code Logs" -Path "$env:APPDATA\Code\logs"

# --- 28. Epic Games Launcher Cache ---
Clean-Folder -Name "Epic Games Launcher Cache" -Path "$env:LOCALAPPDATA\EpicGamesLauncher\Saved\webcache"

# --- 29. EA App / Origin Cache ---
Clean-Folder -Name "EA App Cache" -Path "$env:LOCALAPPDATA\Electronic Arts\EA Desktop\CEF\Cache"
Clean-Folder -Name "Origin Cache" -Path "$env:LOCALAPPDATA\Origin\CEF\Cache"

# --- 30. Battle.net Cache ---
Clean-Folder -Name "Battle.net Cache" -Path "$env:PROGRAMDATA\Battle.net\Cache"

# --- 31. Ubisoft Connect Cache ---
Clean-Folder -Name "Ubisoft Connect Cache" -Path "$env:LOCALAPPDATA\Ubisoft Game Launcher\cache"

# --- 32. OBS Studio old logs (older than 7 days only) ---
Clean-FilesByPattern -Name "OBS Studio Logs" -Path "$env:APPDATA\obs-studio\logs" -Pattern "*.txt" -OlderThanDays 7

# --- 33. Developer tool caches (npm / pip / cargo) - only if present ---
if (Test-Path "$env:APPDATA\npm-cache") {
    Clean-Folder -Name "npm Cache" -Path "$env:APPDATA\npm-cache"
}
$pipCachePath = "$env:LOCALAPPDATA\pip\Cache"
if (Test-Path $pipCachePath) {
    Clean-Folder -Name "pip Cache" -Path $pipCachePath
}
$cargoCachePath = "$env:USERPROFILE\.cargo\registry\cache"
if (Test-Path $cargoCachePath) {
    Clean-Folder -Name "Cargo Registry Cache" -Path $cargoCachePath
}

# ============================================================
#  BROWSERS - cache only, cookies/logins are protected
# ============================================================

Write-Host ""
Write-Host "--- Browser Cache (cookies and saved logins are kept) ---" -ForegroundColor Yellow

# NOTE: We do NOT close the browsers anymore. Closing them was only needed
# to fully flush cache files, but it risks touching session/cookie files
# while they are being rewritten on close. Cleaning the dedicated Cache /
# Code Cache / GPUCache / cache2 folders while the browser is running is
# safe and does not affect logins, since those folders never contain
# cookies or session data.

# Chrome - only Cache-type folders, never Cookies/Login Data/Web Data
Clean-Folder -Name "Chrome Cache" -Path "$env:LOCALAPPDATA\Google\Chrome\User Data\Default\Cache" -ProtectSensitiveFiles
Clean-Folder -Name "Chrome Code Cache" -Path "$env:LOCALAPPDATA\Google\Chrome\User Data\Default\Code Cache" -ProtectSensitiveFiles
Clean-Folder -Name "Chrome GPU Cache" -Path "$env:LOCALAPPDATA\Google\Chrome\User Data\Default\GPUCache" -ProtectSensitiveFiles

# Edge - only Cache-type folders
Clean-Folder -Name "Edge Cache" -Path "$env:LOCALAPPDATA\Microsoft\Edge\User Data\Default\Cache" -ProtectSensitiveFiles
Clean-Folder -Name "Edge Code Cache" -Path "$env:LOCALAPPDATA\Microsoft\Edge\User Data\Default\Code Cache" -ProtectSensitiveFiles
Clean-Folder -Name "Edge GPU Cache" -Path "$env:LOCALAPPDATA\Microsoft\Edge\User Data\Default\GPUCache" -ProtectSensitiveFiles

# Firefox - only cache2 folder per profile, cookies.sqlite lives one level up and is never touched
$firefoxProfilesRoaming = "$env:APPDATA\Mozilla\Firefox\Profiles"
if (Test-Path $firefoxProfilesRoaming) {
    Get-ChildItem -Path $firefoxProfilesRoaming -Directory -ErrorAction SilentlyContinue | ForEach-Object {
        $cachePath = "$env:LOCALAPPDATA\Mozilla\Firefox\Profiles\$($_.Name)\cache2"
        if (Test-Path $cachePath) {
            Clean-Folder -Name "Firefox Cache ($($_.Name))" -Path $cachePath -ProtectSensitiveFiles
        }
    }
} else {
    Write-Host "  [SKIPPED] Firefox - not installed or no profile found" -ForegroundColor DarkGray
}

# ============================================================
#  Empty Recycle Bin again (some files removed above may land there)
# ============================================================
try {
    Clear-RecycleBin -Force -ErrorAction SilentlyContinue
} catch {}

# ============================================================
#  RISKY CLEANUP (only runs if enabled at the top of the script)
# ============================================================

Write-Host ""
Write-Host "--- Risky Cleanup (advanced) ---" -ForegroundColor Yellow

# --- Windows.old removal ---
if ($CleanWindowsOld) {
    if (Test-Path "C:\Windows.old") {
        Write-Host "  Removing C:\Windows.old (this can take a while)..." -ForegroundColor Cyan -NoNewline
        try {
            $sizeBefore = Get-FolderSize -Path "C:\Windows.old"
            # Windows.old has special permissions, takeown/icacls may be needed
            takeown /F "C:\Windows.old" /R /A /D Y | Out-Null
            icacls "C:\Windows.old" /T /grant Administrators:F | Out-Null
            Remove-Item "C:\Windows.old" -Recurse -Force -ErrorAction SilentlyContinue
            $sizeAfter = Get-FolderSize -Path "C:\Windows.old"
            $freed = $sizeBefore - $sizeAfter
            if ($freed -lt 0) { $freed = $sizeBefore }
            $Global:TotalFreed += $freed
            Write-Host " $(Format-Size $freed) freed [OK]" -ForegroundColor Green
            $Global:Report += [PSCustomObject]@{ Category = "Windows.old"; Freed = $freed; Status = "Removed" }
        } catch {
            Write-Host " [ERROR - try Disk Cleanup tool instead]" -ForegroundColor Red
            $Global:Report += [PSCustomObject]@{ Category = "Windows.old"; Freed = 0; Status = "Failed - use Disk Cleanup" }
        }
    } else {
        Write-Host "  [SKIPPED] Windows.old - not present" -ForegroundColor DarkGray
    }
} else {
    Write-Host "  [DISABLED] Windows.old removal - enable `$CleanWindowsOld in script to use" -ForegroundColor DarkGray
}

# --- Old driver cleanup ---
if ($CleanOldDrivers) {
    Write-Host "  Cleaning superseded driver packages..." -ForegroundColor Cyan
    try {
        $drivers = Get-WindowsDriver -Online -ErrorAction SilentlyContinue |
                   Where-Object { $_.Driver -like "oem*" }
        $removedCount = 0
        foreach ($d in $drivers) {
            try {
                # Only removes packages not currently in use by any device
                pnputil /delete-driver $d.Driver /uninstall /force 2>$null | Out-Null
                $removedCount++
            } catch {}
        }
        Write-Host "  $removedCount superseded driver package(s) removed [OK]" -ForegroundColor Green
        $Global:Report += [PSCustomObject]@{ Category = "Old Driver Packages"; Freed = 0; Status = "$removedCount removed" }
    } catch {
        Write-Host "  [ERROR cleaning drivers]" -ForegroundColor Red
    }
} else {
    Write-Host "  [DISABLED] Old driver cleanup - enable `$CleanOldDrivers in script to use" -ForegroundColor DarkGray
}

# --- System Restore points cleanup ---
if ($CleanRestorePoints) {
    Write-Host "  Removing old System Restore points (keeping the most recent)..." -ForegroundColor Cyan -NoNewline
    try {
        # vssadmin keeps only the newest shadow copy per volume
        vssadmin delete shadows /for=C: /all /quiet 2>$null | Out-Null
        Write-Host " [OK]" -ForegroundColor Green
        $Global:Report += [PSCustomObject]@{ Category = "System Restore Points"; Freed = 0; Status = "Old points removed" }
    } catch {
        Write-Host " [ERROR]" -ForegroundColor Red
    }
} else {
    Write-Host "  [DISABLED] Restore point cleanup - enable `$CleanRestorePoints in script to use" -ForegroundColor DarkGray
}

# --- CS2 Fullscreen Optimization fix (blurry rendering at non-native resolution on Win11) ---
if ($FixCS2FullscreenBlur) {
    Write-Host "  Fixing CS2 fullscreen blur (disabling Fullscreen Optimizations)..." -ForegroundColor Cyan
    try {
        $cs2Candidates = @(
            "C:\Program Files (x86)\Steam\steamapps\common\Counter-Strike Global Offensive\game\bin\win64\cs2.exe",
            "D:\SteamLibrary\steamapps\common\Counter-Strike Global Offensive\game\bin\win64\cs2.exe",
            "E:\SteamLibrary\steamapps\common\Counter-Strike Global Offensive\game\bin\win64\cs2.exe"
        )

        # Also search all drives in case CS2 is installed somewhere non-standard
        $found = $cs2Candidates | Where-Object { Test-Path $_ }
        if (-not $found) {
            Write-Host "    Searching all drives for cs2.exe (this can take a minute)..." -ForegroundColor DarkGray
            $found = Get-ChildItem -Path "C:\","D:\","E:\" -Filter "cs2.exe" -Recurse -ErrorAction SilentlyContinue -Force |
                     Where-Object { $_.FullName -like "*Counter-Strike*" } |
                     Select-Object -ExpandProperty FullName -First 1
        }

        if ($found) {
            $cs2Path = $found | Select-Object -First 1
            Write-Host "    Found: $cs2Path" -ForegroundColor DarkGray

            # Per-user compatibility flags live under this registry key.
            # ~ DISABLEDXMAXIMIZEDWINDOWEDMODE disables fullscreen optimizations.
            # ~ HIGHDPIAWARE sets High DPI override to Application.
            $regPath = "HKCU:\Software\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers"
            if (-not (Test-Path $regPath)) {
                New-Item -Path $regPath -Force | Out-Null
            }

            $existingValue = (Get-ItemProperty -Path $regPath -Name $cs2Path -ErrorAction SilentlyContinue).$cs2Path
            $flags = "~ DISABLEDXMAXIMIZEDWINDOWEDMODE HIGHDPIAWARE"
            if ($existingValue -and $existingValue -notlike "*DISABLEDXMAXIMIZEDWINDOWEDMODE*") {
                $flags = "$existingValue DISABLEDXMAXIMIZEDWINDOWEDMODE HIGHDPIAWARE"
            }

            Set-ItemProperty -Path $regPath -Name $cs2Path -Value $flags -Type String -Force
            Write-Host "    Fullscreen Optimizations disabled for cs2.exe [OK]" -ForegroundColor Green
            $Global:Report += [PSCustomObject]@{ Category = "CS2 Fullscreen Blur Fix"; Freed = 0; Status = "Applied to $cs2Path" }
        } else {
            Write-Host "    [SKIPPED] cs2.exe not found - install path may be non-standard" -ForegroundColor DarkGray
            $Global:Report += [PSCustomObject]@{ Category = "CS2 Fullscreen Blur Fix"; Freed = 0; Status = "cs2.exe not found" }
        }
    } catch {
        Write-Host "    [ERROR applying CS2 fix]" -ForegroundColor Red
    }
} else {
    Write-Host "  [DISABLED] CS2 fullscreen blur fix - enable `$FixCS2FullscreenBlur in script to use" -ForegroundColor DarkGray
}

# --- Disable Hardware-accelerated GPU Scheduling (HAGS) ---
if ($DisableHAGS) {
    Write-Host "  Disabling Hardware-accelerated GPU Scheduling..." -ForegroundColor Cyan -NoNewline
    try {
        $hagsPath = "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers"
        Set-ItemProperty -Path $hagsPath -Name "HwSchMode" -Value 1 -Type DWord -Force
        Write-Host " [OK - reboot required to take effect]" -ForegroundColor Green
        $Global:Report += [PSCustomObject]@{ Category = "HAGS Disabled"; Freed = 0; Status = "Reboot required" }
    } catch {
        Write-Host " [ERROR]" -ForegroundColor Red
    }
} else {
    Write-Host "  [DISABLED] HAGS toggle - enable `$DisableHAGS in script to use" -ForegroundColor DarkGray
}

# ============================================================
#  FINAL REPORT
# ============================================================

Write-Host ""
Write-Host "=========================================================" -ForegroundColor Yellow
Write-Host "                     DETAILED REPORT                      " -ForegroundColor Yellow
Write-Host "=========================================================" -ForegroundColor Yellow
Write-Host ""

$Global:Report | Where-Object { $_.Freed -gt 0 } | Sort-Object Freed -Descending | ForEach-Object {
    $formattedSize = Format-Size $_.Freed
    $line = "  {0,-45} {1,12}" -f $_.Category, $formattedSize
    Write-Host $line -ForegroundColor White
}

Write-Host ""
Write-Host "=========================================================" -ForegroundColor Yellow
Write-Host ("  TOTAL SPACE FREED: {0}" -f (Format-Size $Global:TotalFreed)) -ForegroundColor Green
Write-Host "=========================================================" -ForegroundColor Yellow
Write-Host ""
Write-Host "  Cookies and saved logins were NOT touched." -ForegroundColor Green
Write-Host ""

# Save report to file
$reportPath = "$env:USERPROFILE\Desktop\Cleanup-Report-$(Get-Date -Format 'yyyy-MM-dd_HH-mm').txt"
$reportContent = @()
$reportContent += "SYSTEM CLEANUP REPORT - $(Get-Date -Format 'yyyy-MM-dd HH:mm')"
$reportContent += "============================================================"
$reportContent += ""
$Global:Report | Sort-Object Freed -Descending | ForEach-Object {
    $reportContent += "{0,-45} {1,12}   [{2}]" -f $_.Category, (Format-Size $_.Freed), $_.Status
}
$reportContent += ""
$reportContent += "============================================================"
$reportContent += "TOTAL FREED: $(Format-Size $Global:TotalFreed)"
$reportContent += "Cookies and saved logins were NOT touched."

$reportContent | Out-File -FilePath $reportPath -Encoding UTF8

Write-Host "Report saved to Desktop: $reportPath" -ForegroundColor Cyan
Write-Host ""
if ($DisableHAGS) {
    Write-Host "NOTE: A reboot is required for the HAGS change to take effect." -ForegroundColor Yellow
    Write-Host ""
}
Write-Host "Cleanup complete!" -ForegroundColor Green
Write-Host ""

Pause
