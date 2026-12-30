#Requires -RunAsAdministrator

# ============================================================
# CPU GUARD (sound crackle fix):
# The aggressive MMCSS profile (5ms timer resolution, NoLazyMode,
# high scheduling category on audio tasks) can cause audio
# crackling on old / low-core CPUs (e.g. Sandy Bridge i5-2310).
# Skipped when the CPU has < 6 physical cores OR CPU family < 6
# (Haswell). Detection failure = guard is not applied.
# ============================================================
# ============================================================
# SINGLE SOURCE OF TRUTH for the MMCSS SystemProfile (globals + audio
# tasks). gaming.yml only sets the "Games" task, audio.yml the "Pro Audio"
# task; FINALIZE.CMD (former FINALIZE2) no longer touches MMCSS.
#
# Always (every PC): the MMCSS service stays enabled. The audio engine
# (audiodg) and games register their threads with MMCSS; disabling it
# made audio threads run at normal priority (crackles under load).
# Audio / Pro Audio / Playback tasks are put back to the Windows values.
# ============================================================
$MP      = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
$MMCSS   = 'HKLM:\SYSTEM\CurrentControlSet\Services\MMCSS'

function Set-Reg($Path, $Name, $Type, $Value) {
    if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null }
    Set-ItemProperty -Path $Path -Name $Name -Type $Type -Value $Value -Force
}

Set-Reg $MMCSS 'Start' DWord 2
# Windows defaults for the audio tasks (older versions forced Priority 1 / Medium and
# 'Priority When Yielded' 16, and FINALIZE2 then re-forced other values).
Set-Reg "$MP\Tasks\Audio"     'Priority' DWord 6
Set-Reg "$MP\Tasks\Audio"     'Scheduling Category' String 'Medium'
Set-Reg "$MP\Tasks\Pro Audio" 'Priority' DWord 1
Set-Reg "$MP\Tasks\Pro Audio" 'Scheduling Category' String 'High'
Set-Reg "$MP\Tasks\Playback"  'Priority' DWord 3
Set-Reg "$MP\Tasks\Playback"  'Scheduling Category' String 'Medium'
foreach ($task in 'Audio', 'Pro Audio', 'Playback') {
    Remove-ItemProperty -Path "$MP\Tasks\$task" -Name 'Priority When Yielded' -ErrorAction SilentlyContinue
}
# Obsolete / placebo globals from older versions
foreach ($n in 'SchedulerPeriod', 'IdleDetectionCycles', 'MaxThreadsTotal', 'MaxThreadsPerProcess') {
    Remove-ItemProperty -Path $MP -Name $n -ErrorAction SilentlyContinue
}

# Device profile (single source of truth written by DETECT-DEVICE-PROFILE.PS1)
$profileValue = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\LexBoosTOS' -Name 'IsLaptop' -ErrorAction SilentlyContinue).IsLaptop
$isLaptop = ($null -ne $profileValue -and [int]$profileValue -eq 1)

# Values that keep MMCSS (and the 0.5 ms timer it requests) active all the time.
$alwaysActive = @('NoLazyMode', 'LazyModeTimeout', 'AlwaysOn', 'SchedulerTimerResolution')

if ($isLaptop) {
    # Laptop: MMCSS goes back to lazy mode when nothing is playing = CPU can idle (battery).
    foreach ($n in $alwaysActive) { Remove-ItemProperty -Path $MP -Name $n -ErrorAction SilentlyContinue }
    Set-Reg $MP 'SystemResponsiveness'   DWord 10
    Set-Reg $MP 'NetworkThrottlingIndex' DWord 0xffffffff
    Write-Host '[+] Laptop: MMCSS lazy mode kept (battery), SystemResponsiveness=10.'
    exit 0
}

try {
    $cpu = Get-CimInstance -ClassName Win32_Processor -ErrorAction Stop | Select-Object -First 1
    $cores = [int]$cpu.NumberOfCores
    $family = [int]$cpu.Family
    if ($cores -lt 6) {
        Write-Host "[SKIP] CPU guard: only $cores physical cores (< 6) - MMCSS aggressive profile not applied."
        foreach ($n in $alwaysActive) { Remove-ItemProperty -Path $MP -Name $n -ErrorAction SilentlyContinue }
        exit 0
    }
    if ($family -lt 6) {
        Write-Host "[SKIP] CPU guard: CPU family $family (< 6, pre-Haswell) - MMCSS aggressive profile not applied."
        foreach ($n in $alwaysActive) { Remove-ItemProperty -Path $MP -Name $n -ErrorAction SilentlyContinue }
        exit 0
    }
} catch {
    Write-Host "[WARN] CPU guard: detection failed (applied anyway): $_"
}

function Get-DriverType($PnpDeviceId) {
    $driver = (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Enum\$PnpDeviceId" `
        -Name 'Driver' -EA SilentlyContinue).Driver
    if (-not $driver) { return $null }

    $svcName = (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Control\Class\$driver\Ndi" `
        -Name 'Service' -EA SilentlyContinue).Service
    if (-not $svcName) { return $null }
    $svcName = $svcName.TrimEnd('.')

    $imgPath = (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\$svcName" `
        -Name 'ImagePath' -EA SilentlyContinue).ImagePath
    if (-not $imgPath) { return $null }

    $resolved = $imgPath `
        -replace '^\\SystemRoot', $env:SystemRoot `
        -replace '^%SystemRoot%', $env:SystemRoot `
        -replace '^\\\?\?\\',    '' `
        -replace '^System32\\',  "$env:SystemRoot\System32\"

    if (-not (Test-Path $resolved)) { return $null }

    try {
        $bytes = [IO.File]::ReadAllBytes($resolved)
        $text  = [Text.Encoding]::ASCII.GetString($bytes)
        if   ($text -match 'NetAdapter') { return 'NetAdapterCx' }
        elseif ($text -match 'NDIS\.SYS') { return 'NDIS' }
        else { return 'Unknown' }
    } catch { return $null }
}

# ── Detect primary adapter (default route) ────────────────────────────────────
$primaryType = $null

$defaultRoute = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -EA SilentlyContinue |
    Sort-Object RouteMetric | Select-Object -First 1

if ($defaultRoute) {
    $iface = Get-NetAdapter -InterfaceIndex $defaultRoute.ifIndex -EA SilentlyContinue
    if ($iface) {
        $pnp = (Get-CimInstance Win32_NetworkAdapter |
            Where-Object { $_.InterfaceIndex -eq $iface.ifIndex }).PNPDeviceID
        if ($pnp) {
            $primaryType = Get-DriverType $pnp
        }
    }
}

# ── Fallback: scan all ────────────────────────────────────────────────────────
if (-not $primaryType) {
    Get-CimInstance Win32_NetworkAdapter | Where-Object { $null -ne $_.PNPDeviceID } | ForEach-Object {
        $type = Get-DriverType $_.PNPDeviceID
        if ($type -and $type -ne 'Unknown') {
            if (-not $primaryType) { $primaryType = $type }
        }
    }
}

# ── Apply (desktop) ───────────────────────────────────────────────────────────
if ($primaryType -ne 'NDIS') {
    # NetAdapterCx (or unknown) NIC: minimal profile. MMCSS itself stays ENABLED
    # (it used to be disabled here, which broke audio thread priorities).
    foreach ($n in $alwaysActive) { Remove-ItemProperty -Path $MP -Name $n -ErrorAction SilentlyContinue }
    Set-Reg $MP 'SystemResponsiveness'   DWord 10
    Set-Reg $MP 'NetworkThrottlingIndex' DWord 0xffffffff
    Write-Host "[+] Desktop ($primaryType NIC): MMCSS minimal profile (SystemResponsiveness=10)."
} else {
    # NDIS NIC: low-latency profile (MMCSS always active, 0.5 ms scheduler timer)
    Set-Reg $MP 'SystemResponsiveness'     DWord 10
    Set-Reg $MP 'NetworkThrottlingIndex'   DWord 0xffffffff
    Set-Reg $MP 'NoLazyMode'               DWord 1
    Set-Reg $MP 'LazyModeTimeout'          DWord 0xffffffff
    Set-Reg $MP 'AlwaysOn'                 DWord 1
    Set-Reg $MP 'SchedulerTimerResolution' DWord 5000
    Write-Host '[+] Desktop (NDIS NIC): MMCSS low-latency profile applied.'
}
exit 0
