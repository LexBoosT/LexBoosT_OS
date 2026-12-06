#Requires -Version 5.1

# ============================================================
# SVC-SPLIT-DISABLE.PS1
#
# Single source of truth for service host (svchost) grouping.
#
# Since Windows 10 1703, every service runs in its OWN svchost.exe when
# the PC has more than 3.5 GB of RAM (60-90 svchost processes). Raising
# SvcHostSplitThresholdInKB above the installed RAM makes Windows group
# services back by service group: ~20-30 svchost instead, less RAM used
# and fewer processes to schedule.
#
# Trade-off: if one service crashes, the other services of its group
# restart with it. Not applied inside a virtual machine (keeps the
# Hyper-V / VMware integration services isolated).
#
# Behavior:
#   1. REMOVES the old per-service SvcHostSplitDisable values (previous
#      versions grouped a selected list only when RAM < 8 GB): the global
#      threshold below replaces them.
#   2. Sets SvcHostSplitThresholdInKB = installed RAM + 1 GB (in KB).
#      Takes effect after the reboot that ends the installation.
#
# Called by services.yml (Phase 3), elevated (runas: currentUserElevated).
# ============================================================

$ErrorActionPreference = 'Continue'

$regBase = 'HKLM:\SYSTEM\CurrentControlSet\Services\'
$controlKey = 'HKLM:\SYSTEM\CurrentControlSet\Control'

# Services that older versions may have tagged with SvcHostSplitDisable
$RmvList = @(
    'DisplayEnhancementService', 'PcaSvc', 'WdiSystemHost', 'WdiServiceHost',
    'AudioEndpointBuilder', 'DeviceAssociationService', 'NcbService', 'StorSvc',
    'SysMain', 'TextInputManagementService', 'TrkWks', 'hidserv', 'Appinfo',
    'BITS', 'LanmanServer', 'SENS', 'Schedule', 'ShellHWDetection', 'Themes',
    'TokenBroker', 'UserManager', 'ProfSvc', 'UsoSvc', 'WpnService', 'gpsvc',
    'iphlpsvc', 'wuauserv', 'WinHttpAutoProxySvc', 'EventLog', 'TimeBrokerSvc',
    'lmhosts', 'Dhcp', 'FontCache', 'nsi', 'netprofm', 'SstpSvc', 'DispBrokerDesktopSvc',
    'CDPSvc', 'EventSystem', 'LicenseManager', 'SystemEventsBroker', 'Power', 'AppXSvc',
    'ClipSVC', 'camsvc', 'StateRepository', 'FDResPub', 'SSDPSRV', 'Dnscache', 'NlaSvc',
    'LanmanWorkstation', 'CoreMessagingRegistrar', 'DPS', 'NcdAutoSetup', 'bthserv',
    'WbioSrvc', 'TabletInputService', 'WlanSvc', 'Wecsvc', 'wscsvc'
)

Write-Host ('[1/2] Removing per-service SvcHostSplitDisable values ({0} services)...' -f $RmvList.Count)
$removed = 0
foreach ($svc in $RmvList) {
    $path = $regBase + $svc
    try {
        if ((Test-Path $path) -and ($null -ne (Get-ItemProperty -Path $path -Name 'SvcHostSplitDisable' -ErrorAction SilentlyContinue))) {
            Remove-ItemProperty -Path $path -Name 'SvcHostSplitDisable' -ErrorAction Stop
            $removed++
        }
    } catch { }
}
Write-Host ('      {0} values removed' -f $removed)

# Virtual machine: keep Windows' default splitting (integration services isolated)
$isVM = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\LexBoosTOS' -Name 'IsVM' -ErrorAction SilentlyContinue).IsVM
if ($null -ne $isVM -and [int]$isVM -eq 1) {
    Remove-ItemProperty -Path $controlKey -Name 'SvcHostSplitThresholdInKB' -ErrorAction SilentlyContinue
    Write-Host '[2/2] Virtual machine: svchost grouping skipped (Windows default kept)'
    exit 0
}

# Installed RAM in KB (+ 1 GB margin so the threshold is always above the RAM)
$ramKB = 0
try {
    $ramBytes = (Get-CimInstance -ClassName Win32_PhysicalMemory -ErrorAction Stop | Measure-Object -Property Capacity -Sum).Sum
    if (-not $ramBytes) { $ramBytes = (Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop).TotalPhysicalMemory }
    $ramKB = [math]::Ceiling($ramBytes / 1KB)
} catch {
    Write-Host ('      (unable to read RAM: ' + $_.Exception.Message + ')')
}

if ($ramKB -le 0) {
    Write-Host '[2/2] RAM unknown: svchost grouping not applied'
    exit 0
}

$thresholdKB = [math]::Min([double]$ramKB + 1048576, [double][uint32]::MaxValue)
# Write as a DWORD (bit pattern of the unsigned value)
$dword = [BitConverter]::ToInt32([BitConverter]::GetBytes([uint32]$thresholdKB), 0)
Set-ItemProperty -Path $controlKey -Name 'SvcHostSplitThresholdInKB' -Value $dword -Type DWord -Force
Write-Host ('[2/2] SvcHostSplitThresholdInKB = {0} KB (RAM {1:N1} GB): services grouped by svchost group after reboot' -f [uint32]$thresholdKB, ($ramKB / 1MB))
exit 0
