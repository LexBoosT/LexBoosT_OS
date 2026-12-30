$ErrorActionPreference = "Continue"

# Per-user values (HKCU) go to EVERY user profile, Default included (UserHives.psm1).
$userHivesModule = @((Join-Path $PSScriptRoot '..\LexBoosTOS\Scripts\Modules\UserHives.psm1'),
                     (Join-Path $env:SystemRoot 'LexBoosTOS\Scripts\Modules\UserHives.psm1')) |
                   Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if ($userHivesModule) { Import-Module $userHivesModule -Force -DisableNameChecking }
function Set-UserValue([string]$SubKey, [string]$Name, [string]$Type, [string]$Data) {
    if ($userHivesModule) { $null = Set-UserRegistryValue $SubKey $Name $Type $Data }
    else { reg add "HKCU\$SubKey" /v $Name /t $Type /d $Data /f 2>&1 | Out-Null }
}
function Remove-UserValue([string]$SubKey, [string]$Name) {
    if ($userHivesModule) { Remove-UserRegistryValue $SubKey $Name }
    else { Remove-ItemProperty -Path "HKCU:\$SubKey" -Name $Name -ErrorAction SilentlyContinue }
}


function Test-IsIntelCPU {
    [CmdletBinding()]
    [OutputType([bool])]
    param()
    try {
        $cpu = Get-CimInstance -ClassName Win32_Processor -ErrorAction Stop
        return $cpu.Name -match "Intel"
    }
    catch {
        Write-Log '-' "Failed to detect Intel CPU: $_"
        return $false
    }
}

function Test-IsAMD3DVCache {
    [CmdletBinding()]
    [OutputType([bool])]
    param()
    try {
        $cpu = Get-CimInstance -ClassName Win32_Processor -ErrorAction Stop | Select-Object -First 1
        if ($cpu.Name -notmatch "AMD") { return $false }
        if ($cpu.Name -match "X3D") { return $true }
        $knownX3D = @('5800X3D','7800X3D','7900X3D','7950X3D','9800X3D','9900X3D','9950X3D')
        foreach ($model in $knownX3D) { if ($cpu.Name -match $model) { return $true } }
        return $false
    }
    catch { return $false }
}

function Write-Log {
    param([string]$Status, [string]$Message)
    Write-Host "[$Status] $Message"
}

Write-Log '+' 'Applying YML system registry tweaks...'

# Device profile (single source of truth written by DETECT-DEVICE-PROFILE.PS1)
$profileValue = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\LexBoosTOS' -Name 'IsLaptop' -ErrorAction SilentlyContinue).IsLaptop
if ($null -ne $profileValue) {
    $isLaptop = ([int]$profileValue -eq 1)
} else {
    $isLaptop = $false
    try {
        $ch = (Get-CimInstance Win32_SystemEnclosure -ErrorAction Stop).ChassisTypes
        if ($ch | Where-Object { $_ -in @(8,9,10,11,12,13,14,18,21,30,31,32) }) { $isLaptop = $true }
        if (Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue) { $isLaptop = $true }
    } catch { }
}

# ================================================
# DPC KERNEL TWEAKS
# ================================================

Write-Log '+' 'Checking CPU before timer/DPC kernel tweaks...'
$skipTimerTweaks = $false
try {
    $cpuG    = Get-CimInstance -ClassName Win32_Processor -ErrorAction Stop | Select-Object -First 1
    $coresG  = [int]$cpuG.NumberOfCores
    $familyG = [int]$cpuG.Family
} catch {
    $coresG = 0; $familyG = 0
    Write-Log '-' 'CPU guard: detection failed (tweaks applied anyway): $_'
}
if ($coresG -gt 0 -and $coresG -lt 6) {
    Write-Log 'SKIP' "CPU guard: only $coresG physical cores (< 6) - timer/DPC kernel tweaks skipped (audio stability)"
    $skipTimerTweaks = $true
} elseif ($coresG -gt 0 -and $familyG -lt 6) {
    Write-Log 'SKIP' "CPU guard: CPU family $familyG (< 6, pre-Haswell) - timer/DPC kernel tweaks skipped (audio stability)"
    $skipTimerTweaks = $true
}
if ($isLaptop) {
    # Laptop: shorter ticks, global timer requests and per-DPC interrupts keep the CPU
    # out of its deep idle states = battery drain. Values from older versions removed.
    Write-Log 'SKIP' 'Laptop: timer/DPC kernel tweaks skipped (battery), previous values removed'
    $skipTimerTweaks = $true
    $kernelKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\kernel'
    foreach ($n in 'IdealDpcRate','DpcQueueDepth','MinimumDpcRate','ThreadDpcEnable','MaxDynamicTickDuration',
                   'MaximumSharedReadyQueueSize','GlobalTimerResolutionRequests','EnablePerCpuClockTickScheduling',
                   'SplitLargeCaches') {
        Remove-ItemProperty -Path $kernelKey -Name $n -ErrorAction SilentlyContinue
    }
}
if (-not $skipTimerTweaks) {
Write-Log '+' 'Applying DPC kernel tweaks...'
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\kernel' /v 'IdealDpcRate' /t REG_DWORD /d 1 /f 2>&1 | Out-Null
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\kernel' /v 'DpcQueueDepth' /t REG_DWORD /d 1 /f 2>&1 | Out-Null
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\kernel' /v 'MinimumDpcRate' /t REG_DWORD /d 1 /f 2>&1 | Out-Null
}

# ================================================
# SPLIT LARGE CACHES
# ================================================

if (-not $skipTimerTweaks) {
Write-Log '+' 'Enabling split large caches...'
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\kernel' /v 'SplitLargeCaches' /t REG_DWORD /d 1 /f 2>&1 | Out-Null
}

# ================================================
# THREAD DPC
# ================================================

# ThreadDpcEnable=1 is no longer written: threaded DPCs are already enabled by default.

# ================================================
# KERNEL QUEUE / SCHEDULING
# ================================================

if (-not $skipTimerTweaks) {
Write-Log '+' 'Applying kernel scheduling tweaks...'
# MaxDynamicTickDuration is no longer written: Intel desktops get "disabledynamictick yes"
# (DEVICES.PS1 Set-BcdOptimizations), so the dynamic tick it bounded never runs.
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\kernel' /v 'MaximumSharedReadyQueueSize' /t REG_DWORD /d 128 /f 2>&1 | Out-Null
}

# Cleanup of values written by older versions (upgrade path):
#  - ThreadDpcEnable (= Windows default), MaxDynamicTickDuration (see above)
#  - CLOCK TIMER Ki*/ClockTimer*: kernel variables, not registry settings, no effect
foreach ($n in 'ThreadDpcEnable','MaxDynamicTickDuration',
               'KiClockTimerPerCpu','ClockTimerPerCpu','KiClockTimerHighLatency','ClockTimerHighLatency',
               'KiClockTimerAlwaysOnPresent','ClockTimerAlwaysOnPresent') {
    Remove-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\kernel' -Name $n -ErrorAction SilentlyContinue
}


# D3D11_*/D3D12_* values under HKLM\SOFTWARE\Microsoft\DirectX removed: not read by the
# DirectX runtime or drivers (no effect).

function Test-IntelIGpu {
    try {
        return [bool](Get-CimInstance Win32_VideoController -ErrorAction Stop |
            Where-Object { $_.Name -and ($_.Name -match 'Intel|Iris|UHD|Arc') } |
            Select-Object -First 1)
    } catch { return $false }
}

$hasIntelIGpu = Test-IntelIGpu
# Laptop: these values keep the GPU and the internal panel out of their low-power states
# (panel self refresh, frame buffer compression, device power) = battery drain. Desktop only.
if (-not $hasIntelIGpu -and -not $isLaptop) {
# ================================================
# DXGKrnl (DIRECTX GRAPHICS KERNEL)
# ================================================

Write-Log '+' 'Applying DirectX Graphics Kernel tweaks...'
# (DXGKrnl Dxgk* values removed: they are driver DDI names, not settings)
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' /v 'CreateGdiPrimaryOnSlaveGPU' /t REG_DWORD /d 1 /f 2>&1 | Out-Null

# ================================================
# GRAPHICS DRIVERS (GPU SCHEDULING & POWER)
# ================================================
Write-Log '+' 'Applying Graphics Drivers tweaks...'
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' /v 'PowerSavingModeEnabled' /t REG_DWORD /d 0 /f 2>&1 | Out-Null
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' /v 'PanelSelfRefresh' /t REG_DWORD /d 0 /f 2>&1 | Out-Null
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' /v 'ForceOffScreenTimeout' /t REG_DWORD /d 0 /f 2>&1 | Out-Null
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' /v 'MaximumAdapterCount' /t REG_DWORD /d 4 /f 2>&1 | Out-Null
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' /v 'ForceDirectFlip' /t REG_DWORD /d 1 /f 2>&1 | Out-Null
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' /v 'ForceSecondaryFlipSupport' /t REG_DWORD /d 1 /f 2>&1 | Out-Null
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' /v 'EnableWDDM23Synchronization' /t REG_DWORD /d 1 /f 2>&1 | Out-Null
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' /v 'WDDM2LockManagement' /t REG_DWORD /d 1 /f 2>&1 | Out-Null
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' /v 'DiagnosticsBufferExpansionTime' /t REG_DWORD /d 300 /f 2>&1 | Out-Null
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' /v 'ExternalDiagnosticsBufferSize' /t REG_DWORD /d 65536 /f 2>&1 | Out-Null
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' /v 'DpiMapIommuContiguous' /t REG_DWORD /d 1 /f 2>&1 | Out-Null
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\DMM' /v 'ModeListCaching' /t REG_DWORD /d 1 /f 2>&1 | Out-Null
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\DMM' /v 'EnableVirtualRefreshRateOnExternalMonitor' /t REG_DWORD /d 1 /f 2>&1 | Out-Null
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\DMM' /v 'ShortLinkTrainingTimeout' /t REG_DWORD /d 100 /f 2>&1 | Out-Null
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\DMM' /v 'LongLinkTrainingTimeout' /t REG_DWORD /d 500 /f 2>&1 | Out-Null
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Power' /v 'DisableDevicePowerRequired' /t REG_DWORD /d 1 /f 2>&1 | Out-Null
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Scheduler' /v 'EnableFrameBufferCompression' /t REG_DWORD /d 0 /f 2>&1 | Out-Null
}
# (fin garde iGPU Intel / portable - DXGKrnl + GraphicsDrivers)
if ($isLaptop) {
    $gd = 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'
    foreach ($n in 'PowerSavingModeEnabled','PanelSelfRefresh','ForceOffScreenTimeout') { Remove-ItemProperty -Path $gd -Name $n -ErrorAction SilentlyContinue }
    Remove-ItemProperty -Path "$gd\Power" -Name 'DisableDevicePowerRequired' -ErrorAction SilentlyContinue
    Remove-ItemProperty -Path "$gd\Scheduler" -Name 'EnableFrameBufferCompression' -ErrorAction SilentlyContinue
}

# ================================================
# DIRECT3D / DIRECTDRAW (legacy DX7-era keys)
# ================================================
# The old MMX/AGP/RGB rasterizer values were removed (no effect on DX9+ games).
# EnumReference/EnumNullDevice=1 could make old games enumerate the software
# reference / null device: removed on upgrade.
foreach ($d3dKey in 'HKLM:\SOFTWARE\Microsoft\Direct3D\Drivers','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Direct3D\Drivers') {
    foreach ($n in 'EnumReference','EnumNullDevice','EnumRamp','EnumSeparateMMX','UseMMXForRGB','ForceRgbRasterizer') {
        Remove-ItemProperty -Path $d3dKey -Name $n -ErrorAction SilentlyContinue
    }
}
Remove-UserValue 'SOFTWARE\Microsoft\Direct3D' 'MMX Fast Path'
Remove-UserValue 'SOFTWARE\Microsoft\Direct3D' 'FlipNoVsync'

# ================================================
# KERNEL / SESSION MANAGER (existing)
# ================================================

# Timer kernel tweaks
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\kernel' /v 'TimerCheckFlags' /t REG_DWORD /d 0 /f 2>&1 | Out-Null
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\kernel' /v 'SerializeTimerExpiration' /t REG_DWORD /d 1 /f 2>&1 | Out-Null
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\kernel' /v 'EnableWerUserReporting' /t REG_DWORD /d 0 /f 2>&1 | Out-Null
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\kernel' /v 'InterruptSteeringFlags' /t REG_DWORD /d 17 /f 2>&1 | Out-Null
# DriveRemappingMitigation: security mitigation (drive letter remapping), no measured
# performance gain - left at the Windows default. Value from older versions removed.
Remove-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\kernel' -Name 'DriveRemappingMitigation' -ErrorAction SilentlyContinue
# Security mitigations KEPT (SEHOP, CFG export suppression, Spectre/Meltdown): ~0-2 % on
# Zen 3+/Intel 12th gen+, not worth the exposure. Values from older versions removed.
Remove-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\kernel' -Name 'DisableExceptionChainValidation' -ErrorAction SilentlyContinue
Remove-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\kernel' -Name 'DisableControlFlowGuardExportSuppression' -ErrorAction SilentlyContinue

# TimeBroker\TimerResolution removed (not a Windows setting, no effect).

# Psched (QoS) timer tweaks (TimerTweaks)
if (-not $skipTimerTweaks) {
reg add 'HKLM\SOFTWARE\Policies\Microsoft\Windows\Psched' /v 'MaxOutstandingSends' /t REG_DWORD /d 0 /f 2>&1 | Out-Null
reg add 'HKLM\SOFTWARE\Policies\Microsoft\Windows\Psched' /v 'NonBestEffortLimit' /t REG_DWORD /d 0 /f 2>&1 | Out-Null
}
if (-not $skipTimerTweaks) {
if (-not (Test-IsAMD3DVCache)) {
    reg add 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\kernel' /v 'EnablePerCpuClockTickScheduling' /t REG_DWORD /d 1 /f 2>&1 | Out-Null
}
}

# Memory Management
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' /v 'DisablePageCombining' /t REG_DWORD /d 1 /f 2>&1 | Out-Null
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' /v 'DisablePagingExecutive' /t REG_DWORD /d 1 /f 2>&1 | Out-Null
Remove-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' -Name 'FeatureSettingsOverride' -ErrorAction SilentlyContinue
Remove-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' -Name 'FeatureSettingsOverrideMask' -ErrorAction SilentlyContinue

if (-not $skipTimerTweaks) {
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\kernel' /v 'GlobalTimerResolutionRequests' /t REG_DWORD /d 1 /f 2>&1 | Out-Null
}

# DisableDiagnosticTracing
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\Diagnostics\Performance' /v 'DisableDiagnosticTracing' /t REG_DWORD /d 1 /f 2>&1 | Out-Null

# ================================================
# WINDOWS / RIT / DESKTOP HEAP
# ================================================

reg add 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Windows' /v 'DesktopHeapLogging' /t REG_DWORD /d 0 /f 2>&1 | Out-Null

# ================================================
# DIRECTX (existing)
# ================================================

# DirectXUserGlobalSettings is set by GRAPHICS.PS1 ("SwapEffectUpgradeEnable=1;", merged with
# the user's other DirectX settings). The '0' written here was not a valid value.

# ================================================
# NETWORK / DMA / MISCELLANEOUS (existing)
# ================================================

reg add 'HKLM\SYSTEM\CurrentControlSet\Services\LanmanWorkstation\Parameters' /v 'DisableBandwidthThrottling' /t REG_DWORD /d 1 /f 2>&1 | Out-Null

# Windows Search: respect power modes (battery-friendly indexing)
reg add 'HKLM\Software\Microsoft\Windows Search\Gather\Windows\SystemIndex' /v 'RespectPowerModes' /t REG_DWORD /d 1 /f 2>&1 | Out-Null

# Background apps: disable (RAM/IO savings)
Set-UserValue 'SOFTWARE\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications' 'GlobalUserDisabled' REG_DWORD 1
Set-UserValue 'SOFTWARE\Microsoft\Windows\CurrentVersion\Search' 'BackgroundAppGlobalToggle' REG_DWORD 0

# ================================================
# EXPLORER DESKTOP TWEAKS (existing)
# ================================================

reg add 'HKLM\SYSTEM\CurrentControlSet\Control' /v 'WaitToKillServiceTimeout' /t REG_SZ /d 2000 /f 2>&1 | Out-Null
Set-UserValue 'SOFTWARE\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'SystemUsesLightTheme' REG_DWORD 0
Set-UserValue 'SOFTWARE\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'AppsUseLightTheme' REG_DWORD 0
Set-UserValue 'SOFTWARE\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'EnabledBlurBehind' REG_DWORD 0
reg delete 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Desktop\NameSpace\{e88865ea-0e1c-4e20-9aa6-edcd0212c87c}' /f 2>&1 | Out-Null
reg delete 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Desktop\NameSpace\{f874310e-b6b7-47dc-bc84-b9e6b38f5903}' /f 2>&1 | Out-Null
Set-UserValue 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'TaskbarBadges' REG_DWORD 0
Set-UserValue 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'TaskbarFlashing' REG_DWORD 0
# ==================================================
# IFEO - background process CPU priority
# NOTE: Windows Search AND Defender stay FUNCTIONAL (indexer + anti-malware
# engine untouched). Only CPU/IO scheduling priority of background processes
# is lowered so they do not steal cycles from network/gaming threads.
# ==================================================
reg add 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\SearchIndexer.exe\PerfOptions' /v 'CpuPriorityClass' /t REG_DWORD /d 5 /f 2>&1 | Out-Null
reg add 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\SearchProtocolHost.exe\PerfOptions' /v 'CpuPriorityClass' /t REG_DWORD /d 5 /f 2>&1 | Out-Null
reg add 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\MoUsoCoreWorker.exe\PerfOptions' /v 'CpuPriorityClass' /t REG_DWORD /d 5 /f 2>&1 | Out-Null
reg add 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\PhoneExperienceHost.exe\PerfOptions' /v 'CpuPriorityClass' /t REG_DWORD /d 5 /f 2>&1 | Out-Null
reg add 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\spoolsv.exe\PerfOptions' /v 'CpuPriorityClass' /t REG_DWORD /d 1 /f 2>&1 | Out-Null
foreach ($ifeoP in 'SecurityHealthService.exe','SecurityHealthSystray.exe','SecurityHealthHost.exe') {
    $k = "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\$ifeoP\PerfOptions"
    reg add $k /v 'CpuPriorityClass' /t REG_DWORD /d 1 /f 2>&1 | Out-Null
    reg add $k /v 'IoPriority' /t REG_DWORD /d 0 /f 2>&1 | Out-Null
    reg add $k /v 'PagePriority' /t REG_DWORD /d 0 /f 2>&1 | Out-Null
    # EcoQoS / WorkingSetLimitInKB are not IFEO PerfOptions settings (no effect): removed.
    reg delete $k /v 'EcoQoS' /f 2>&1 | Out-Null
    reg delete $k /v 'WorkingSetLimitInKB' /f 2>&1 | Out-Null
}

if ($userHivesModule) { Dismount-UserHives }
Write-Log '+' 'System tweaks applied'
exit 0
