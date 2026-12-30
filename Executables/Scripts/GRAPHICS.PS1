#Requires -Version 5.1

[CmdletBinding()]
param()

$ErrorActionPreference = 'Continue'

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'Restarting as Administrator...'
    Start-Process -FilePath PowerShell -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -Verb RunAs
    exit 0
}

function Write-Log {
    param([string]$Status, [string]$Message)
    Write-Host "[$Status] $Message"
}

Write-Host '============================================'
Write-Host '       GRAPHICS Registry Tweaks'
Write-Host '============================================'

function Test-IntelIGpu {
    try {
        return [bool](Get-CimInstance Win32_VideoController -ErrorAction Stop |
            Where-Object { $_.Name -and ($_.Name -match 'Intel|Iris|UHD|Arc') } |
            Select-Object -First 1)
    } catch { return $false }
}

$hasIntelIGpu = Test-IntelIGpu

# Device profile (single source of truth written by DETECT-DEVICE-PROFILE.PS1)
$profileValue = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\LexBoosTOS' -Name 'IsLaptop' -ErrorAction SilentlyContinue).IsLaptop
$isLaptop = ($null -ne $profileValue -and [int]$profileValue -eq 1)
# GPU latency tolerances / aggressive P-state boost keep the GPU out of its low-power
# states: skipped on Intel iGPU (Code 43 history) AND on every laptop (battery).
$skipGpuPower = $hasIntelIGpu -or $isLaptop

foreach ($n in 'AdjustWorkerThreadPriority','AudioDgAutoBoostPriority','AutoSyncToCPUPriority','ForegroundPriorityBoost','FrameServerAutoBoostPriority') {
    Remove-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Scheduler' -Name $n -ErrorAction SilentlyContinue
}
$regValues = @(
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\Microsoft-Windows-Rdp-Graphics-RdpIdd-Trace'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\MonitorDataStore'; Name = 'AutoColorManagementEnabled'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'; Name = 'DisableVersionMismatchCheck'; Value = '0'; Type = 'REG_DWORD' }
    # (GPU scheduler *Boost*/*Priority* = 0 removed: they DISABLED the foreground / audio / camera
    #  GPU priority boosts, the opposite of the goal. Deleted on upgrade at the top of this script.)
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\DirectStorage'; Name = 'EnableDirectStorage'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\DirectStorage'; Name = 'EnableOptimizations'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'; Name = 'UseGpuTimer'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'; Name = 'EnableAggressivePStateBoost'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Power'; Name = 'DefaultLatencyToleranceNoContext'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Power'; Name = 'DefaultLatencyToleranceIdle0'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Power'; Name = 'DefaultLatencyToleranceIdle1'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Power'; Name = 'DefaultLatencyToleranceOther'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Power'; Name = 'DefaultD3TransitionLatencyActivelyUsed'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Power'; Name = 'DefaultD3TransitionLatencyIdleNoContext'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Power'; Name = 'DefaultD3TransitionLatencyIdleShortTime'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Power'; Name = 'LatencyToleranceDefault'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Power'; Name = 'LatencyToleranceFSVP'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Power'; Name = 'MonitorLatencyTolerance'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Power'; Name = 'MonitorRefreshLatencyTolerance'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Power'; Name = 'ExitLatencyCheckEnabled'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Microsoft\Direct3D'; Name = 'EnableDebugging'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Power'; Name = 'ExitLatency'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Microsoft\Direct3D'; Name = 'DisableVidMemVBs'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Microsoft\DirectDraw'; Name = 'DisableMMX'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\SOFTWARE\Microsoft\Direct3D'; Name = 'EnableDebugging'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\SOFTWARE\Microsoft\Direct3D'; Name = 'FullDebug'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\SOFTWARE\Microsoft\Direct3D'; Name = 'LoadDebugRuntime'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\SOFTWARE\Microsoft\Direct3D'; Name = 'DisableMMX'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\SOFTWARE\Microsoft\Direct3D\Drivers'; Name = 'SoftwareOnly'; Value = '0'; Type = 'REG_DWORD' }
)

# Per-user values go to EVERY user profile: logged-on accounts, the other accounts
# (hives loaded by AME) and the Default profile (accounts created later).
# HKU\.DEFAULT entries only target the logon screen (LocalSystem profile).
$userHivesModule = @((Join-Path $PSScriptRoot '..\LexBoosTOS\Scripts\Modules\UserHives.psm1'),
                     (Join-Path $env:SystemRoot 'LexBoosTOS\Scripts\Modules\UserHives.psm1')) |
                   Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if ($userHivesModule) {
    Import-Module $userHivesModule -Force -DisableNameChecking
    $regValues = Expand-HkcuEntries -Entries $regValues
} else {
    Write-Log '-' 'UserHives.psm1 not found: per-user values applied to the current account only'
}

$set = 0
foreach ($entry in $regValues) {
    if ($skipGpuPower -and ($entry.Path -match 'GraphicsDrivers\\Power' -or $entry.Name -in @('UseGpuTimer','EnableAggressivePStateBoost'))) {
        Write-Log '-' "Skipped (Intel iGPU / laptop): $($entry.Name)"
        # Upgrade path: remove the value if an older version wrote it.
        Remove-ItemProperty -Path $entry.Path -Name $entry.Name -ErrorAction SilentlyContinue
        continue
    }
    try {
        if (-not (Test-Path $entry.Path)) { New-Item -Path $entry.Path -Force -ErrorAction Stop | Out-Null }
        $propType = switch ($entry.Type) { 'REG_SZ' { 'String' } 'REG_EXPAND_SZ' { 'ExpandString' } 'REG_DWORD' { 'DWord' } 'REG_BINARY' { 'Binary' } 'REG_NONE' { 'None' } default { 'String' } }
        New-ItemProperty -Path $entry.Path -Name $entry.Name -Value $entry.Value -PropertyType $propType -Force -ErrorAction Stop | Out-Null
        $set++
    } catch { Write-Log '-' "Failed: $_" }
}

Write-Log '+' "$set registry values set"

# ----------------------------------------------------------------------------
# Optimizations for windowed games (Settings > Display > Graphics): DX10/11
# windowed and borderless games use the flip model = lower latency, VRR and
# Auto HDR possible. Stored in DirectXUserGlobalSettings as "Key=Value;" pairs:
# the other user settings (Auto HDR, VRR...) are kept.
# ----------------------------------------------------------------------------
# Every user profile (Default included), each one keeping its own other DirectX settings.
$dxTargets = if ($userHivesModule) { Get-UserHiveNames | ForEach-Object { "Registry::HKU\$_\Software\Microsoft\DirectX\UserGpuPreferences" } }
             else { @('HKCU:\Software\Microsoft\DirectX\UserGpuPreferences') }
foreach ($dxKey in $dxTargets) {
try {
    if (-not (Test-Path $dxKey)) { New-Item -Path $dxKey -Force | Out-Null }
    $current = (Get-ItemProperty -Path $dxKey -Name 'DirectXUserGlobalSettings' -ErrorAction SilentlyContinue).DirectXUserGlobalSettings
    $pairs = [ordered]@{}
    if ($current) {
        foreach ($part in ($current -split ';')) {
            if ($part -match '^\s*([^=]+)=(.*)$') { $pairs[$Matches[1].Trim()] = $Matches[2].Trim() }
        }
    }
    $pairs['SwapEffectUpgradeEnable'] = '1'
    $newValue = (($pairs.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ';') + ';'
    Set-ItemProperty -Path $dxKey -Name 'DirectXUserGlobalSettings' -Value $newValue -Type String -Force
    Write-Log '+' "Optimizations for windowed games enabled ($newValue) - $dxKey"
} catch { Write-Log '-' "Windowed games optimizations failed ($dxKey): $_" }
}
if ($userHivesModule) { Dismount-UserHives }

# ----------------------------------------------------------------------------
# Hardware-accelerated GPU scheduling (HAGS): lower CPU overhead / latency, and
# required by DLSS Frame Generation. Enabled when a NVIDIA / AMD / Intel Arc GPU
# is present (ignored by Windows if the driver does not support it). Not forced
# on Intel integrated-only systems or in a VM.
# ----------------------------------------------------------------------------
$lexVm = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\LexBoosTOS' -Name 'IsVM' -ErrorAction SilentlyContinue).IsVM
$hasDedicatedGpu = [bool](Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -match 'NVIDIA|GeForce|RTX|Radeon|AMD|Arc' } | Select-Object -First 1)
if ($hasDedicatedGpu -and -not ($null -ne $lexVm -and [int]$lexVm -eq 1)) {
    New-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' -Name 'HwSchMode' -Value 2 -PropertyType DWord -Force | Out-Null
    Write-Log '+' 'Hardware-accelerated GPU scheduling enabled (HwSchMode=2, after reboot)'
} else {
    Write-Log '-' 'HAGS left at Windows default (no NVIDIA/AMD/Arc GPU, or VM)'
}

exit 0
