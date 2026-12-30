#Requires -RunAsAdministrator

param(
    [switch]$DryRun,
    [switch]$SkipImod
)

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
$Host.UI.RawUI.WindowTitle = 'DEVICE TWEAKER - Auto-Optimization'

# Keep window open on error or completion
try {

# ──────────────────────────────────────────────
# LOGGING
function Write-Log {
    param([string]$Status, [string]$Message)
    Write-Host "[$Status] $Message"
}

# Log kept in ProgramData (the playbook's temp folder is deleted after deployment).
$Script:LogDir = Join-Path $env:ProgramData 'LexBoosTOS\Logs'
$null = New-Item -ItemType Directory -Path $Script:LogDir -Force -ErrorAction SilentlyContinue
$Script:LogPath = Join-Path $Script:LogDir "DeviceTweakerAuto_$(Get-Date -Format 'yyyyMMdd_HHmmss').log"
function _log($msg) {
    $line = "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff')] $msg"
    Add-Content -Path $Script:LogPath -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
    Write-Log '+' $line
}
function _info($msg)  { Write-Log '+' "$msg";     _log "[INFO]  $msg" }
function _warn($msg)  { Write-Log '-' "$msg";     _log "[WARN]  $msg" }
function _err($msg)   { Write-Log '-' "$msg";     _log "[ERROR] $msg" }
function _ok($msg)    { Write-Log '+' "$msg";     _log "[OK]    $msg" }

# ──────────────────────────────────────────────
# PHASE 1 ─ CPU TOPOLOGY
# ──────────────────────────────────────────────
_info "=== PHASE 1: CPU Topology Discovery ==="

# Real topology from Windows (GetLogicalProcessorInformationEx) and the interrupt-load
# probe used by the benchmark below (NtQuerySystemInformation). Both are language
# independent: no performance-counter names, no core-count arithmetic, no CPU-name list.
if (-not ('LexIrqProbe' -as [type])) {
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Threading;

public static class LexIrqProbe
{
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetLogicalProcessorInformationEx(int relationship, IntPtr buffer, ref uint length);

    [DllImport("ntdll.dll")]
    private static extern int NtQuerySystemInformation(int infoClass, IntPtr buffer, int length, out int returnLength);

    public class Core { public int Efficiency; public ulong Mask; }
    public class Cache { public uint Size; public ulong Mask; }

    private delegate void EntryHandler(IntPtr p);

    private static void Walk(int relation, EntryHandler onEntry)
    {
        uint len = 0;
        GetLogicalProcessorInformationEx(relation, IntPtr.Zero, ref len);
        if (len == 0) return;
        IntPtr buf = Marshal.AllocHGlobal((int)len);
        try
        {
            if (!GetLogicalProcessorInformationEx(relation, buf, ref len)) return;
            long end = buf.ToInt64() + len;
            IntPtr p = buf;
            while (p.ToInt64() < end)
            {
                int size = Marshal.ReadInt32(p, 4);
                if (size <= 0) break;
                if (Marshal.ReadInt32(p, 0) == relation) onEntry(p);
                p = new IntPtr(p.ToInt64() + size);
            }
        }
        finally { Marshal.FreeHGlobal(buf); }
    }

    // PROCESSOR_RELATIONSHIP: EfficiencyClass at +9, GroupMask.Mask at +32, Group at +40.
    public static Core[] GetCores()
    {
        var list = new List<Core>();
        Walk(0, delegate(IntPtr p)
        {
            if (Marshal.ReadInt16(p, 40) != 0) return;            // processor group 0 only (64 CPUs)
            list.Add(new Core { Efficiency = Marshal.ReadByte(p, 9), Mask = (ulong)Marshal.ReadInt64(p, 32) });
        });
        return list.ToArray();
    }

    // CACHE_RELATIONSHIP: Level at +8, CacheSize at +12, GroupMask.Mask at +40, Group at +48.
    public static Cache[] GetL3()
    {
        var list = new List<Cache>();
        Walk(2, delegate(IntPtr p)
        {
            if (Marshal.ReadByte(p, 8) != 3 || Marshal.ReadInt16(p, 48) != 0) return;
            list.Add(new Cache { Size = (uint)Marshal.ReadInt32(p, 12), Mask = (ulong)Marshal.ReadInt64(p, 40) });
        });
        return list.ToArray();
    }

    // % of each logical processor's time spent in interrupts + DPCs over 'seconds'.
    // SYSTEM_PROCESSOR_PERFORMANCE_INFORMATION (48 bytes): DpcTime at +24, InterruptTime at +32 (100 ns).
    public static double[] SampleInterruptLoad(int seconds, int count)
    {
        long[] a = Read(count);
        var sw = Stopwatch.StartNew();
        Thread.Sleep(Math.Max(1, seconds) * 1000);
        long[] b = Read(count);
        double elapsed = sw.Elapsed.Ticks;
        var r = new double[count];
        for (int i = 0; i < count; i++)
            r[i] = Math.Max(0.0, Math.Min(100.0, (b[i] - a[i]) / elapsed * 100.0));
        return r;
    }

    private static long[] Read(int count)
    {
        int len = count * 48;
        IntPtr buf = Marshal.AllocHGlobal(len);
        try
        {
            int ret;
            int status = NtQuerySystemInformation(8, buf, len, out ret);
            if (status != 0) throw new InvalidOperationException("NtQuerySystemInformation 0x" + status.ToString("X8"));
            var v = new long[count];
            for (int i = 0; i < count; i++)
            {
                IntPtr e = new IntPtr(buf.ToInt64() + i * 48);
                v[i] = Marshal.ReadInt64(e, 24) + Marshal.ReadInt64(e, 32);
            }
            return v;
        }
        finally { Marshal.FreeHGlobal(buf); }
    }
}
'@
}

$CpuInfo = [PSCustomObject]@{
    PrimaryP     = [System.Collections.Generic.List[int]]::new()
    PrimaryE     = [System.Collections.Generic.List[int]]::new()
    AllP         = [System.Collections.Generic.List[int]]::new()
    AllE         = [System.Collections.Generic.List[int]]::new()
    ByCore       = @{}
    Cores        = [System.Collections.Generic.List[object]]::new()   # Index, LPS, P, VCache, Load
    Logical      = [Math]::Min(64, [Environment]::ProcessorCount)
    PhysCores    = 0
    SMT          = $false
    Hybrid       = $false
    HasVCache    = $false
    Vendor       = ''
    Name         = ''
    MultiCcd     = $false      # 3D V-Cache on ONE of two CCDs (7900X3D/7950X3D/9900X3D/9950X3D)
    TargetCcd    = 0
    TargetCcdLps = [System.Collections.Generic.List[int]]::new()    # LPs that may take device interrupts
}

try {
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $CpuInfo.Name   = $cpu.Name.Trim()
    $CpuInfo.Vendor = $cpu.Manufacturer.Trim()
} catch { _warn "CPU name detection failed: $_" }

$probeCores = @(); $l3 = @()
try { $probeCores = @([LexIrqProbe]::GetCores()) } catch { _warn "CPU.TOPO: core probe failed: $_" }
try { $l3 = @([LexIrqProbe]::GetL3()) } catch { _warn "CPU.TOPO: cache probe failed: $_" }

# 3D V-Cache: an L3 bigger than the standard 32 MiB. "MultiCcd" = V-Cache on one CCD only.
$stdL3 = 32MB
$vMask = [UInt64]0
foreach ($c in $l3) { if ($c.Size -gt $stdL3) { $vMask = $vMask -bor [UInt64]$c.Mask } }
$CpuInfo.HasVCache = ($vMask -ne 0)
$CpuInfo.MultiCcd  = $CpuInfo.HasVCache -and (@($l3 | Where-Object { $_.Size -le $stdL3 }).Count -gt 0)

$maxEff = 0; $minEff = 0
if ($probeCores.Count) {
    $maxEff = ($probeCores | Measure-Object -Property Efficiency -Maximum).Maximum
    $minEff = ($probeCores | Measure-Object -Property Efficiency -Minimum).Minimum
}
$CpuInfo.Hybrid = ($maxEff -ne $minEff)

$ci = 0
foreach ($c in $probeCores) {
    $mask = [UInt64]$c.Mask
    $lps = @(0..63 | Where-Object { (($mask -shr $_) -band 1) -eq 1 })
    if (-not $lps.Count) { continue }
    $isP = (-not $CpuInfo.Hybrid) -or ($c.Efficiency -eq $maxEff)
    $isV = $CpuInfo.MultiCcd -and (($mask -band $vMask) -ne 0)
    $CpuInfo.ByCore["Core$ci"] = $lps
    [void]$CpuInfo.Cores.Add([pscustomobject]@{ Index = $ci; LPS = $lps; P = $isP; VCache = $isV; Load = 0.0 })
    if ($lps.Count -gt 1) { $CpuInfo.SMT = $true }
    if ($isP) { [void]$CpuInfo.PrimaryP.Add($lps[0]); foreach ($l in $lps) { [void]$CpuInfo.AllP.Add($l) } }
    else      { [void]$CpuInfo.PrimaryE.Add($lps[0]); foreach ($l in $lps) { [void]$CpuInfo.AllE.Add($l) } }
    if (-not $isV) { foreach ($l in $lps) { [void]$CpuInfo.TargetCcdLps.Add($l) } }
    $ci++
}
if (-not $CpuInfo.Cores.Count) {
    # Probe unavailable: one "core" per logical processor (no SMT pairing).
    _warn "CPU.TOPO: fallback - one core per logical processor"
    for ($i = 0; $i -lt $CpuInfo.Logical; $i++) {
        $CpuInfo.ByCore["Core$i"] = @($i)
        [void]$CpuInfo.Cores.Add([pscustomobject]@{ Index = $i; LPS = @($i); P = $true; VCache = $false; Load = 0.0 })
        [void]$CpuInfo.PrimaryP.Add($i); [void]$CpuInfo.AllP.Add($i); [void]$CpuInfo.TargetCcdLps.Add($i)
    }
}
$CpuInfo.PhysCores = $CpuInfo.Cores.Count
if ($CpuInfo.MultiCcd) { $CpuInfo.TargetCcd = 1 }

_log "CPU: $($CpuInfo.Name) | Vendor=$($CpuInfo.Vendor) | Logical=$($CpuInfo.Logical) | Cores=$($CpuInfo.PhysCores) | SMT=$($CpuInfo.SMT) | Hybrid=$($CpuInfo.Hybrid)"
foreach ($c in $CpuInfo.Cores) { _log ("CPU.CORE: {0,2} LPs=[{1}] P={2} VCache={3}" -f $c.Index, ($c.LPS -join ','), $c.P, $c.VCache) }

# 3D V-Cache on one CCD only: device interrupts go to the CCD WITHOUT V-Cache, the V-Cache
# CCD stays free for the game. Single-CCD X3D (5800X3D/7800X3D/9800X3D): every core is the
# same, normal rules apply.
$IsAmdX3D = $CpuInfo.HasVCache
if ($CpuInfo.MultiCcd) { _log "CPU.X3D: 3D V-Cache on one CCD - device interrupts on the other CCD, V-Cache CCD kept for the game" }
elseif ($IsAmdX3D)     { _log "CPU.X3D: single-CCD 3D V-Cache - normal rules" }

_log "CPU.PRIMARY.P: [$($CpuInfo.PrimaryP -join ',')]"
_log "CPU.PRIMARY.E: [$($CpuInfo.PrimaryE -join ',')]"
_log "CPU.TARGET.CCD: LPs allowed for device interrupts=[$($CpuInfo.TargetCcdLps -join ',')]"

# ──────────────────────────────────────────────
# PHASE 2 ─ DEVICE SCAN
# ──────────────────────────────────────────────
_info "=== PHASE 2: Device Scan & Classification ==="

$skipPatterns = @(
    '^ACPI\\AMDI00(10|30)\\','^ACPI\\PNP0103','^ACPI\\PNP0501',
    '^PCI\\VEN_1022&DEV_14DB','^PCI\\VEN_1022&DEV_14DD','^ACPI\\INTC1055\\',
    '^PCI\\VEN_8086&DEV_51E8','^PCI\\VEN_8086&DEV_A73E'
)
$Devices = [System.Collections.Generic.List[PSCustomObject]]::new()
$WifiIdSet = @{}
$rawDevices = Get-CimInstance Win32_PnPEntity -EA SilentlyContinue | Where-Object { $_.Status -in @('OK','Unknown') }
if (-not $rawDevices) { $rawDevices = Get-PnpDevice -PresentOnly -EA SilentlyContinue | Where-Object { $_.Status -in @('OK','Unknown') } }
_log "SCAN: $($rawDevices.Count) present PnP devices"

$physicalDisks = Get-CimInstance Win32_DiskDrive -EA SilentlyContinue

# USB role detection REMOVED by policy (USB stock): USB controllers never reach
# classification, so their child roles (keyboard/mouse/HID) are no longer probed.

# Audio endpoint detection
function _audioEndpoints($deviceId, $name) {
    try {
        $audioDevs = Get-CimInstance Win32_SoundDevice -EA SilentlyContinue
        foreach ($ad in $audioDevs) {
            if ($ad.PNPDeviceID -eq $deviceId -or ($ad.Name -and $ad.Name -eq $name)) {
                return $ad.Name
            }
        }
    } catch {}
    return $name
}

foreach ($dev in $rawDevices) {
    $did = if ($dev.PNPDeviceID) { $dev.PNPDeviceID } else { $dev.DeviceID }; if (-not $did) { continue }
    $dname  = if ($dev.Name) { $dev.Name } else { $did }
    $dclass = if ($dev.PNPClass) { $dev.PNPClass } else { '' }
    $dstatus = if ($dev.Status) { $dev.Status } else { 'OK' }

    # Skip filters
    if ($dstatus -notin @('OK','Unknown')) { _log "SCAN.SKIP: $did status=$dstatus"; continue }
    if ($did -match 'ACPI\\PNP0100') { continue }
    $skip = $false
    foreach ($p in $skipPatterns) { if ($did -match $p) { _log "SCAN.SKIP.PAT: $did"; $skip = $true; break } }
    if ($skip) { continue }
    if ($dname -match '(?i)(virtual|loopback|hyper-v|vmware|wan miniport|tap|tun|isatap|teredo|npcap|vb-?audio|voicemeeter|virtual cable|virtual audio|broadcast|software device)') { _log "SCAN.SKIP.VIRT: $did"; continue }
    if ($dclass -eq 'Bluetooth' -or $dname -match '(?i)Bluetooth') { continue }
    if ($dclass -eq 'System' -and $dname -match '(?i)(PCI Express Root Port|PCI-to-PCI Bridge|PCI standard.*bridge|SMBus|LPC Controller|ISA Bridge|I2C|SPI|GPIO|PS/2)') { continue }
    if ($dclass -eq 'Ports' -or $dname -match '(?i)\b(COM\d+|Serial Port|Communications Port)') { continue }
    if ($dclass -eq 'System' -and $dname -match '(?i)ACPI') { continue }
    if ($dclass -eq 'Display' -and ($dname -match '(?i)VirtualBox' -or $did -match 'VEN_80EE')) { continue }
    if ($dclass -eq 'USB' -and $did -match '(?i)\\VEN_10DE\\') { _log "SCAN.SKIP.NVIDIA.USB: $did"; continue }
    if ($dclass -eq 'Net' -and $dname -match '(?i)(Wi-?Fi|Wireless|802\.11|WLAN)') { _log "SCAN.SKIP.WIFI: $did"; continue }
    # POLICY 2026 (USB stock): every USB controller/hub is left at Windows defaults:
    # no MSI forcing, no DevicePriority, no affinity, no IMOD - USB is untouched.
    if ($dclass -eq 'USB' -and -not (Test-Path "HKLM:\SYSTEM\CurrentControlSet\Enum\$did\Device Parameters\Interrupt Management")) { _log "SCAN.SKIP.USB.POLICY: $did (USB left 100% stock)"; continue }

    # Classification
    $kind = 'OTHER'; $isWifi = $false; $isXhci = $false; $isCx = $false
    # USB (xHCI/controllers/hubs) never reaches classification: excluded earlier
    # via SCAN.SKIP.USB.POLICY - USB is left 100% stock (no MSI/priority/affinity).
    if ($dclass -eq 'Display') { $kind = 'GPU' }
    elseif ($dclass -eq 'Net') {
        # Detect NetAdapterCx vs NDIS
        try {
            $svcKey = "HKLM:\SYSTEM\CurrentControlSet\Enum\$did"
            $svcName = (Get-ItemProperty $svcKey -Name Service -EA SilentlyContinue).Service
            if ($svcName) {
                $svcReg = "HKLM:\SYSTEM\CurrentControlSet\Services\$svcName"
                $dpName = (Get-ItemProperty $svcReg -Name DisplayName -EA SilentlyContinue).DisplayName
                $imgPath = (Get-ItemProperty $svcReg -Name ImagePath -EA SilentlyContinue).ImagePath
                if (($dpName -match '(?i)netadapter') -or ($imgPath -match '(?i)netadaptercx|netadapter\.sys')) {
                    $isCx = $true
                }
            }
        } catch {}
        $kind = if ($isCx) { 'NET_CX' } else { 'NET_NDIS' }
    }
    elseif ($dclass -in @('SCSIAdapter','HDC','IDE','Storage')) { $kind = 'STOR' }
    elseif ($dclass -in @('MEDIA','AudioEndpoint') -or $dname -match '(?i)High Definition Audio|HD Audio|Audio Controller') { $kind = 'AUDIO' }
    elseif ($dclass -eq 'HID' -and $dname -match '(?i)mouse|USB Input Device') { $kind = 'MOUSE' }
    # xHCI host controllers: no longer classified (MSI forcing disabled by user).
    # Every USB-class device falls through to 'OTHER' -> SCAN.SKIP.OTHER.

    if ($kind -eq 'OTHER') { _log "SCAN.SKIP.OTHER: $did class=$dclass"; continue }

    # Check Interrupt Management key
    $regBase = "SYSTEM\CurrentControlSet\Enum\$did"
    $imKey = "HKLM:\$regBase\Device Parameters\Interrupt Management"
    if (-not (Test-Path $imKey)) { _log "SCAN.SKIP.NOIM: $did"; continue }

    $usbRoles = ''; $audioEndpoints = ''; $isIntegratedGpu = $false; $diskTag = ''

    if ($kind -eq 'AUDIO') { $audioEndpoints = _audioEndpoints $did $dname }
    if ($kind -eq 'GPU') {
        # Names: UHD/HD/Iris, "Intel(R) Graphics" (Core Ultra / Arrow Lake), "Intel(R) Arc(TM) Graphics"
        # (Meteor/Lunar Lake iGPU, NOT the discrete "Arc(TM) A770 Graphics"), AMD APUs.
        $isIntegratedGpu = $dname -match '(?i)(Intel.*UHD|Intel.*HD Graphics|Intel.*Iris|^Intel\(R\) Graphics\b|^Intel\(R\) Arc\(TM\) Graphics$|AMD Radeon.*Graphics\s*$|AMD Radeon\(TM\) Graphics)'
        # Name-independent fallback: the Intel iGPU always sits on PCI bus 0 (00:02.0).
        if (-not $isIntegratedGpu -and $did -match '^PCI\\VEN_8086&') {
            try {
                $bus = (Get-PnpDeviceProperty -InstanceId $did -KeyName 'DEVPKEY_Device_BusNumber' -ErrorAction Stop).Data
                if ($null -ne $bus -and [int]$bus -eq 0) { $isIntegratedGpu = $true }
            } catch {}
        }
    }
    if ($kind -eq 'STOR') {
        if ($dname -match '(?i)NVM\s*Express|NVMe') { $diskTag = 'SSD' }
        elseif ($dname -match '(?i)\bSATA\b|AHCI|IDE') {
            $hasSsd = ($physicalDisks | Where-Object { $_.MediaType -in @(4,5) }).Count -gt 0
            $diskTag = if ($hasSsd) { 'SSD' } else { 'HDD' }
        }
    }

    [void]$Devices.Add([PSCustomObject]@{
        Name = $dname; InstanceId = $did; Class = $dclass; RegBase = $regBase
        Kind = $kind; UsbRoles = $usbRoles; AudioEndpoints = $audioEndpoints
        IsIntegratedGpu = $isIntegratedGpu; IsWifi = $isWifi; IsXhci = $isXhci
        IsNetCx = $isCx; DiskTag = $diskTag
    })
    _log "SCAN: $kind $did name=$dname usbRoles=$usbRoles audio=$audioEndpoints wifi=$isWifi iGPU=$isIntegratedGpu cx=$isCx"
}

$Devices = @($Devices | Sort-Object { @{MOUSE=1;XHCI=1;GPU=2;AUDIO=3;NET_NDIS=4;NET_CX=4;STOR=5}[$_.Kind] }, 'Name')
_info "Scanned $($Devices.Count) tunable devices | WiFi=$($WifiIdSet.Count)"

# ──────────────────────────────────────────────
# PHASE 3 ─ FILTERING
# ──────────────────────────────────────────────
_info "=== PHASE 4: Device Filtering ==="
$SkipAutoIds = @{}; $MsiOnlyGpuIds = @{}

# USB filtering block removed by policy (2026, USB stock): USB devices never
# enter $Devices, so no USB controller can reach MSI/priority/affinity paths.
foreach ($d in $Devices | Where-Object Kind -eq GPU) {
    if ($d.IsIntegratedGpu) { $MsiOnlyGpuIds[$d.InstanceId] = $true; _log "AUTO.MSIONLY.GPU: $($d.InstanceId)" }
}
foreach ($d in $Devices | Where-Object Kind -eq AUDIO) {
    $isSpdif = $d.AudioEndpoints -match '(?i)S/PDIF|SPDIF|Digital Output'
    $isDisplay = $d.Name -match '(?i)(NVIDIA.*High Definition Audio|AMD.*High Definition Audio|HDMI|Display Audio|DP\s*Audio)' -or
                 $d.AudioEndpoints -match '(?i)(HDMI|DisplayPort|DP\s*Audio)'
    if ($isSpdif -or $isDisplay) {
        $SkipAutoIds[$d.InstanceId] = $true
        _log "AUTO.SKIP.AUDIO: $($d.InstanceId) ($(if($isSpdif){'S/PDIF'}else{'Display/HDMI'}))"
    }
}

# ──────────────────────────────────────────────
# SAFETY HELPERS (27.01): interrupt-capability check, backup, stale-value cleanup
# ──────────────────────────────────────────────
# DEVPKEY_PciDevice_InterruptSupport bitmask: 1 = line-based, 2 = MSI, 4 = MSI-X. $null = unknown.
function _interruptSupport($instanceId) {
    try {
        $v = (Get-PnpDeviceProperty -InstanceId $instanceId -KeyName 'DEVPKEY_PciDevice_InterruptSupport' -ErrorAction Stop).Data
        if ($null -ne $v) { return [int]$v }
    } catch {}
    return $null
}

$Script:BackupDir = Join-Path $env:ProgramData 'LexBoosTOS\Backups\InterruptManagement'
$Script:BackupIndex = [System.Collections.Generic.List[PSCustomObject]]::new()
$Script:BackupDirSecured = $false
$Script:BackupDirFailed  = $false

# SECURITY: the boot check scheduled below runs as SYSTEM from files in this folder. ProgramData
# lets any standard user create subfolders (and the creator owns them), so a user could create
# LexBoosTOS\Backups\InterruptManagement before the playbook runs and later swap the scripts or
# index.json (reg import as SYSTEM) = local privilege escalation. Before writing anything:
# links in the chain are removed, LexBoosTOS and Backups are given back to Administrators with
# the default ProgramData permissions, and the backup folder itself is locked to SYSTEM and
# Administrators only (owner Administrators, no inheritance). Each file is deleted before it is
# written so a planted link is never written through.
function _secureBackupDir {
    $sidSystem = [System.Security.Principal.SecurityIdentifier]'S-1-5-18'
    $sidAdmins = [System.Security.Principal.SecurityIdentifier]'S-1-5-32-544'
    $root  = Join-Path $env:ProgramData 'LexBoosTOS'
    $chain = @($root, (Join-Path $root 'Backups'), $Script:BackupDir)
    foreach ($p in $chain) {
        $item = Get-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
        if ($item -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            _warn "SECURITY: $p was a link - removed"
            if ($item.PSIsContainer) { [IO.Directory]::Delete($p) } else { [IO.File]::Delete($p) }   # the link only, never its target
        } elseif ($item -and -not $item.PSIsContainer) {
            _warn "SECURITY: $p was a file - removed"
            [IO.File]::Delete($p)
        }
        $null = New-Item -ItemType Directory -Path $p -Force -ErrorAction Stop
        $acl = New-Object System.Security.AccessControl.DirectorySecurity
        $acl.SetOwner($sidAdmins)
        if ($p -eq $Script:BackupDir) {
            $acl.SetAccessRuleProtection($true, $false)
            foreach ($sid in $sidSystem, $sidAdmins) {
                $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule(
                    $sid, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow')))
            }
        } else {
            $acl.SetAccessRuleProtection($false, $false)   # no explicit rule: inherited ProgramData defaults only
        }
        Set-Acl -LiteralPath $p -AclObject $acl -ErrorAction Stop   # owner and DACL in one call
    }
    # Never trust a silent failure: the boot check must not be scheduled from an unlocked folder.
    $chk = Get-Acl -LiteralPath $Script:BackupDir -ErrorAction Stop
    $bad = @($chk.Access | Where-Object { $_.AccessControlType -eq 'Allow' -and
        $_.IdentityReference.Translate([System.Security.Principal.SecurityIdentifier]).Value -notin 'S-1-5-18', 'S-1-5-32-544' })
    $owner = (New-Object System.Security.Principal.NTAccount $chk.Owner).Translate([System.Security.Principal.SecurityIdentifier]).Value
    if (-not $chk.AreAccessRulesProtected -or $bad.Count -or $owner -ne 'S-1-5-32-544') { throw "permissions not applied (owner $($chk.Owner))" }
    # Leftovers from an earlier run or planted by a user: links removed, the rest re-owned and
    # set back to the locked folder's permissions.
    foreach ($c in @(Get-ChildItem -LiteralPath $Script:BackupDir -Force -ErrorAction SilentlyContinue)) {
        if ($c.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            _warn "SECURITY: link $($c.FullName) removed"
            if ($c.PSIsContainer) { [IO.Directory]::Delete($c.FullName) } else { [IO.File]::Delete($c.FullName) }
        }
    }
    & icacls.exe $Script:BackupDir /setowner '*S-1-5-32-544' /T /C /Q 2>&1 | Out-Null
    & icacls.exe (Join-Path $Script:BackupDir '*') /reset /T /C /Q 2>&1 | Out-Null
    _log "SECURITY: $Script:BackupDir locked to SYSTEM + Administrators"
}
function _newFile($path) { if (Test-Path -LiteralPath $path) { [IO.File]::Delete($path) } }

function _backupDevice($d) {
    if ($DryRun) { return }
    if ($Script:BackupIndex | Where-Object { $_.InstanceId -eq $d.InstanceId }) { return }
    if (-not $Script:BackupDirSecured -and -not $Script:BackupDirFailed) {
        try { _secureBackupDir; $Script:BackupDirSecured = $true }
        catch { $Script:BackupDirFailed = $true; _err "SECURITY: could not lock $Script:BackupDir - no backup and no boot check this run: $($_.Exception.Message)" }
    }
    if ($Script:BackupDirFailed) { return }
    $safe = ($d.InstanceId -replace '[\\/:*?"<>|&]', '_')
    $regKey = "HKLM\$($d.RegBase)\Device Parameters\Interrupt Management"
    $file = Join-Path $Script:BackupDir "$safe.reg"
    $existed = Test-Path "HKLM:\$($d.RegBase)\Device Parameters\Interrupt Management"
    if ($existed) { _newFile $file; & reg.exe export $regKey $file /y 2>&1 | Out-Null }
    [void]$Script:BackupIndex.Add([PSCustomObject]@{ InstanceId = $d.InstanceId; Key = $regKey; File = $(if ($existed) { $file } else { '' }) })
}

# MessageNumberLimit = 0 leaves an MSI-only device with NO interrupt (Code 43). Never write it;
# remove a 0 left by an older LexBoosT version.
function _removeZeroMessageLimit($msiP, $id) {
    try {
        $cur = (Get-ItemProperty -Path $msiP -Name MessageNumberLimit -ErrorAction Stop).MessageNumberLimit
        if ($null -ne $cur -and [int]$cur -eq 0) {
            if (-not $DryRun) { Remove-ItemProperty -Path $msiP -Name MessageNumberLimit -ErrorAction SilentlyContinue }
            _warn "CLEANUP: $id MessageNumberLimit=0 removed"
        }
    } catch {}
}

# ──────────────────────────────────────────────
# PHASE 4 ─ CPU ASSIGNMENT
# ──────────────────────────────────────────────
_info "=== PHASE 5: CPU Assignment ==="

$orderedDevices = $Devices |
    Where-Object { -not $WifiIdSet.ContainsKey($_.InstanceId) -and -not $SkipAutoIds.ContainsKey($_.InstanceId) -and -not $MsiOnlyGpuIds.ContainsKey($_.InstanceId) -and $_.Kind -ne 'STOR' -and $_.Kind -ne 'MOUSE' -and $_.Kind -ne 'GPU' -and $_.Kind -ne 'XHCI' }

$prioMap = @{ GPU = 2; NET_NDIS = 3; NET_CX = 3; STOR = 4; AUDIO = 5 }
$orderedDevices = @($orderedDevices | Sort-Object { $prioMap[$_.Kind] })

_log "AUTO.ORDER: $($orderedDevices.Count) devices for affinity assignment"

function Get-PhysicalCores {
    return @($CpuInfo.Cores | Where-Object { $_.LPS.Count -and -not ($_.LPS | Where-Object { $_ -ge 64 }) })
}

$Results = [System.Collections.Generic.List[PSCustomObject]]::new()

function Test-AffinityMaskValid {
    param([UInt64]$Mask, [int]$LogicalCount)
    if ($Mask -eq 0) { return $false }
    if ($LogicalCount -le 0) { return $false }
    for ($i = 0; $i -lt 64; $i++) {
        if (($Mask -shr $i) -band 1) {
            if ($i -ge $LogicalCount) { return $false }
        }
    }
    return $true
}

# NIC vendor RSS confinement (vendor-agnostic): the PnP AssignmentSetOverride bounds the
# initial MSI-X vector affinity. The DPC RSS (real packet work) targets the processors in the
# vendor's RSS-enabled list, which by default is ALL cores. This finds that vendor knob (PnP or
# service Device Parameters) and, if it exists as a numeric mask, confines it to the NIC's pinned
# cores. Reports only otherwise (some drivers manage RSS in the UI only). Read-only in DryRun.
function _nicVendorRSS { param($d, $mask)
      $rb = "HKLM:\$($d.RegBase)"   # RegBase is relative; needs the HKLM:\ prefix
    $svc = $null
    try { $svc = (Get-ItemProperty -Path $rb -ErrorAction SilentlyContinue).Service } catch {}
    $svcDP = if ($svc) { "HKLM:\SYSTEM\CurrentControlSet\Services\$svc\Device Parameters" } else { $null }
    $bases = @("$rb\Device Parameters", $svcDP) | Where-Object { $_ -and (Test-Path $_) }
    $found = @(); $candidates = @()
    foreach ($base in $bases) {
        $keys = @($base) + @((Get-ChildItem $base -Recurse -ErrorAction SilentlyContinue | ForEach-Object { $_.PSPath }))
        foreach ($k in $keys) {
            $vals = Get-ItemProperty -Path $k -ErrorAction SilentlyContinue
            if (-not $vals) { continue }
            foreach ($m in ($vals | Get-Member -ErrorAction SilentlyContinue)) {
                if ($m.Name -match '^(PSChildName|PSDrive|PSScriptRoot|PSParent|PSPath)$') { continue }
                if ($m.Name -match 'RSS|Queue|Vendor|Moderation|IntMod|MessageNumber') { $found += ("{0}\{1}" -f (Split-Path $k -Leaf), $m.Name) }
                if ($m.Name -match 'RSS') {
                    $v = $vals | Select-Object -ExpandProperty $m.Name -ErrorAction SilentlyContinue
                    if ($null -ne $v -and ($v -is [int] -or $v -is [long] -or $v -is [uint32] -or $v -is [uint64])) {
                        $candidates += [ordered]@{ K = $k; N = $m.Name }
                    }
                }
            }
        }
    }
    if ($DryRun) {
        if ($candidates.Count) { $ct = ($candidates | ForEach-Object { "{0}\{1}" -f (Split-Path $_.K -Leaf), $_.N }) -join '; '; _log "DRYRUN NIC-RSS: $($d.InstanceId) -> would confine RSS mask 0x$($mask.ToString('X')) on: $ct" }
        elseif ($found.Count) { _log "DRYRUN NIC-RSS: $($d.InstanceId) svc=$svc -> vendor knobs present: $($found -join '; ')" }
        else { _warn "DRYRUN NIC-RSS: $($d.InstanceId) svc=$svc -> no RSS/queue knob in registry (driver-managed / UI-only). PnP 2-core pin is the registry-level confine." }
        return
    }
    if ($candidates.Count) {
        foreach ($c in $candidates) {
            Set-ItemProperty -Path $c.K -Name $c.N -Value ([UInt64]$mask) -Force -ErrorAction SilentlyContinue
            _log "NIC-RSS: $($d.InstanceId) -> confined {0}\{1} = 0x{2:X}" -f (Split-Path $c.K -Leaf), $c.N, ([UInt64]$mask)
        }
    }
    elseif ($found.Count) {
        _log "NIC-RSS: $($d.InstanceId) svc=$svc -> vendor knobs present (not a numeric RSS mask, left as-is): $($found -join '; ')"
    }
    else {
        _warn "NIC-RSS: $($d.InstanceId) svc=$svc -> no RSS/queue/moderation knob in registry (driver-managed / UI-only). PnP 2-core pin is the registry-level confine."
    }
}
# ---------------------------------------------------------------------------
# BENCHMARK: real interrupt + DPC time of every logical processor over 5 s
# (NtQuerySystemInformation). The cores that take the device interrupts are the
# least loaded ones, instead of fixed positions.
# ---------------------------------------------------------------------------
_info "=== BENCHMARK: interrupt + DPC load per logical processor (5 s) ==="
$Script:IrqLoad = $null
try {
    $Script:IrqLoad = [LexIrqProbe]::SampleInterruptLoad(5, $CpuInfo.Logical)
    for ($i = 0; $i -lt $Script:IrqLoad.Count; $i++) { _log ("BENCH: CPU {0,2} = {1:0.000} %" -f $i, $Script:IrqLoad[$i]) }
} catch { _warn "BENCH: measurement failed ($_) - cores ordered by index" }
foreach ($c in $CpuInfo.Cores) {
    $sum = 0.0
    if ($Script:IrqLoad) { foreach ($l in $c.LPS) { if ($l -lt $Script:IrqLoad.Count) { $sum += $Script:IrqLoad[$l] } } }
    $c.Load = [Math]::Round($sum, 3)
}

$physCores = @(Get-PhysicalCores)
# Never the core of CPU 0 (system/timer work).
$pool = @($physCores | Where-Object { $_.LPS -notcontains 0 })
# Hybrid Intel: P-cores only.
if ($CpuInfo.Hybrid) { $pp = @($pool | Where-Object { $_.P }); if ($pp.Count -ge 2) { $pool = $pp } }
# Dual-CCD X3D: only the CCD without V-Cache (the V-Cache CCD is kept for the game).
if ($CpuInfo.MultiCcd) {
    $fp = @($pool | Where-Object { -not $_.VCache })
    if ($fp.Count -ge 2) { $pool = $fp } else { _warn "AUTO.X3D: frequency CCD too small - V-Cache cores allowed" }
}
# Least loaded first (benchmark), then lowest index.
$pool = @($pool | Sort-Object -Property @{Expression='Load';Ascending=$true}, @{Expression='Index';Ascending=$true})
if ($pool.Count -lt 2) { $pool = @($physCores) }
_log "AUTO.POOL (least loaded first): $(($pool | ForEach-Object { 'Core{0}[{1}]={2:0.000}%' -f $_.Index, ($_.LPS -join '+'), $_.Load }) -join ' ')"

$lowThreadCpu = ($CpuInfo.Logical -le 8)
if ($lowThreadCpu) { _warn "AUTO.LOWTHREADS: $($CpuInfo.Logical) logical processors - interrupt AFFINITY pinning skipped (MSI + priority only), except the wired NIC and the dedicated GPU on a desktop." }

$isLaptopChassis = $false
try {
    $chassis = Get-CimInstance Win32_SystemEnclosure -EA SilentlyContinue | Select-Object -ExpandProperty ChassisTypes
    $mobileTypes = @(8,9,10,11,12,14,18,21,30,31)
    if ($chassis -and ($chassis | Where-Object { $mobileTypes -contains $_ })) { $isLaptopChassis = $true }
} catch { $isLaptopChassis = $false }
# Single source of truth written by DETECT-DEVICE-PROFILE.PS1 (also catches battery-only detection)
$lexProfile = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\LexBoosTOS' -Name 'IsLaptop' -ErrorAction SilentlyContinue).IsLaptop
if ($null -ne $lexProfile -and [int]$lexProfile -eq 1) { $isLaptopChassis = $true }
if ($isLaptopChassis) { _warn "AUTO.LAPTOP: portable chassis - interrupt AFFINITY pinning skipped (MSI + priority only)." }
$skipAffinity = $lowThreadCpu -or $isLaptopChassis

_log "AUTO.CPU: physical cores = [$($pool | ForEach-Object { $_.LPS -join '+' })], SMT=$($CpuInfo.SMT)"

# ---------------------------------------------------------------------------
# GPU (dedicated core): the graphics driver interrupt/DPC path is the biggest
# source of frametime jitter. Pin it to the least loaded core of the pool in the
# benchmark above (pool[0]); the core of CPU 0 is never used. The GPU core is
# reserved: no NIC/storage/audio interrupt shares it. The NIC takes the next cores.
# ---------------------------------------------------------------------------
$gpuEntries = @($Devices | Where-Object { $_.Kind -eq 'GPU' -and -not $MsiOnlyGpuIds.ContainsKey($_.InstanceId) })
if ($gpuEntries.Count -and $pool.Count -ge 1) {
    $gpuCore = $pool[0]
    $gpuLps = @($gpuCore.LPS)
    $gpuMask = [UInt64]0
    foreach ($l in $gpuLps) { $gpuMask = $gpuMask -bor ([UInt64]1 -shl $l) }
    # Like the NIC, a dedicated GPU overrides the LOWTHREADS guard on a desktop, as long as at
    # least 5 cores besides CPU 0's remain (GPU 1 + NIC 2 + 2 left to the game). Measured on an
    # 8-thread i9-9900K (HT off) with xperf: CPU 0 interrupt+DPC time -45 to -60 %, GPU ISR
    # durations unchanged. The laptop guard still applies.
    $gpuOverrideLowThreads = $lowThreadCpu -and (-not $isLaptopChassis) -and ($pool.Count -ge 5)
    $gpuSkip = $skipAffinity -and -not $gpuOverrideLowThreads
    if ($gpuOverrideLowThreads) { _log "AUTO.GPU.LOWTHREADS.OVERRIDE: desktop, $($pool.Count) cores besides CPU 0 - dedicated GPU still gets its own core" }
    $gpuValid = (-not $gpuSkip) -and (Test-AffinityMaskValid -Mask $gpuMask -LogicalCount $CpuInfo.Logical)
    if ($gpuSkip) { _warn "AUTO.GPU: affinity guard active (laptop/low threads) - GPU gets MSI + priority only" }
    foreach ($d in $gpuEntries) {
        [void]$Results.Add([PSCustomObject]@{ Device=$d; LPs=$gpuLps; Mask=$gpuMask; Policy='SpecCPU'; Prio='High'; AffinityValid=$gpuValid })
        _ok "AUTO.GPU: $($d.Name) -> Core=$($gpuLps -join '+') Mask=0x$($gpuMask.ToString('X')) valid=$gpuValid"
    }
    if ($pool.Count -ge 2) {
        $pool = @($pool | Where-Object { ($_.LPS -join '+') -ne ($gpuCore.LPS -join '+') })
        _log "AUTO.GPU.RESERVE: core [$($gpuCore.LPS -join '+')] reserved - GPU dedicated (least loaded core in the benchmark)"
    } else {
        _log "AUTO.GPU.SHARE: single-core pool - GPU shares core (no reservation possible)"
    }
} elseif ($gpuEntries.Count) {
    _warn "AUTO.GPU: no core in pool - GPU MSI + priority only"
}

$pi = 0
foreach ($d in $orderedDevices) {
    $nicCount = if ($d.Kind -match 'NET') { [Math]::Min(2, $pool.Count) } else { 1 }
    $lps = @()
    foreach ($k in 0..($nicCount-1)) { $c = $pool[($pi + $k) % $pool.Count]; $lps += @($c.LPS) }
    $pi += $nicCount
    if (-not $lps.Count) { _warn "AUTO: $($d.Kind) $($d.InstanceId) -> no core available"; continue }

    $mask = [UInt64]0; foreach ($l in $lps) { $mask = $mask -bor ([UInt64]1 -shl $l) }

    $policy = 'SpecCPU'
    $affinityRestricted = $d.Kind -eq 'AUDIO'
    if ($affinityRestricted) { _log "AUTO.RESTRICT: $($d.Kind) $($d.InstanceId) -> MSI + priority only (affinity restricted in 27.01)" }
      # NIC overrides the LOWTHREADS guard: pinning the NIC to 2 cores on an 8-thread CPU is safe
      # (it is the whole point of RSS/DPC confinement). The laptop guard still applies.
      $nicOverrideLowThreads = ($d.Kind -match 'NET') -and $lowThreadCpu -and (-not $isLaptopChassis)
      $skipAffEff = $skipAffinity -and -not $nicOverrideLowThreads
      $affinityValid = if ($skipAffEff -or $affinityRestricted) { $false } else { Test-AffinityMaskValid -Mask $mask -LogicalCount $CpuInfo.Logical }
    if (-not $affinityValid) {
        _warn "AUTO.TOPO.INVALID: $($d.Kind) $($d.InstanceId) Mask=0x$($mask.ToString('X')) invalid for Logical=$($CpuInfo.Logical) — falling back to MSI+priority only (no AssignmentSetOverride)"
    }

    [void]$Results.Add([PSCustomObject]@{ Device=$d; LPs=$lps; Mask=$mask; Policy=$policy; Prio='High'; AffinityValid=$affinityValid })
    if ($d.Kind -match 'NET') { _nicVendorRSS -d $d -mask $mask }
    _log "AUTO: $($d.Kind) $($d.InstanceId) -> Core=$($lps -join '+') Mask=0x$($mask.ToString('X')) valid=$affinityValid"
}

# ──────────────────────────────────────────────
# PHASE 5 ─ APPLY REGISTRY
# ──────────────────────────────────────────────
_info "=== PHASE 6: Apply Registry Settings ==="

function _applyDevice($r) {
    $d = $r.Device; $rb = $d.RegBase
    $imKey = "HKLM:\$rb\Device Parameters\Interrupt Management"
    $intSup = _interruptSupport $d.InstanceId
    if ($null -ne $intSup -and -not ($intSup -band 6)) {
        _warn "APPLY.SKIP.NOMSI: $($d.Kind) $($d.InstanceId) InterruptSupport=$intSup (no MSI/MSI-X) - left stock"
        return
    }
    if ($DryRun) { _log "DRYRUN: $($d.InstanceId) Kind=$($d.Kind) LP=[$($r.LPs -join ',')] InterruptSupport=$intSup"; return }

    try {
        _backupDevice $d
        $null = New-Item "$imKey" -Force -EA SilentlyContinue
        # MSI (MessageNumberLimit is never written - see _removeZeroMessageLimit)
        $msiP = "$imKey\MessageSignaledInterruptProperties"
        $null = New-Item $msiP -Force -EA SilentlyContinue
        Set-ItemProperty $msiP -Name MSISupported -Value 1 -Type DWord -Force
        _removeZeroMessageLimit $msiP $d.InstanceId
        # Priority
        $affP = "$imKey\Affinity Policy"
        $null = New-Item $affP -Force -EA SilentlyContinue
        $pv = @{Low=1;Normal=2;High=3}[$r.Prio]
        Set-ItemProperty $affP -Name DevicePriority -Value $pv -Type DWord -Force

        if ($r.AffinityValid) {
            $polV = @{MachineDefault=0;All=1;Single=2;AllClose=3;SpecCPU=4;SpreadMessages=5}[$r.Policy]
            Set-ItemProperty $affP -Name DevicePolicy -Value $polV -Type DWord -Force
            $bytes = if ([Environment]::Is64BitOperatingSystem) { [BitConverter]::GetBytes([UInt64]$r.Mask) } else { [BitConverter]::GetBytes([UInt32]$r.Mask) }
            Set-ItemProperty $affP -Name AssignmentSetOverride -Value $bytes -Type Binary -Force
            _ok "APPLY: $($d.Kind) $($d.InstanceId) LP=[$($r.LPs -join ',')]"
        } else {
            Set-ItemProperty $affP -Name DevicePolicy -Value 0 -Type DWord -Force
            Remove-ItemProperty $affP -Name AssignmentSetOverride -ErrorAction SilentlyContinue
            _ok "APPLY.TOPO.SAFE: $($d.Kind) $($d.InstanceId) MSI+priority only (affinity skipped)"
        }
    } catch { _err "APPLY.FAIL: $($d.InstanceId): $_" }
}

# Integrated GPUs: left 100% stock. The driver INF already sets MSISupported=1, and on
# hybrid laptops the iGPU drives the internal panel: a bad interrupt value = Code 43,
# single refresh rate, no brightness. Only values written by older LexBoosT builds are removed.
foreach ($d in $Devices | Where-Object { $MsiOnlyGpuIds.ContainsKey($_.InstanceId) }) {
    $imKey = "HKLM:\$($d.RegBase)\Device Parameters\Interrupt Management"
    if (-not $DryRun) { _backupDevice $d }
    _removeZeroMessageLimit "$imKey\MessageSignaledInterruptProperties" $d.InstanceId
    if (-not $DryRun) {
        foreach ($n in 'DevicePolicy','AssignmentSetOverride','DevicePriority') {
            Remove-ItemProperty -Path "$imKey\Affinity Policy" -Name $n -ErrorAction SilentlyContinue
        }
    }
    _log "APPLY.IGPU.STOCK: $($d.InstanceId) (no MSI/affinity/priority change)"
}

foreach ($d in $Devices | Where-Object { $SkipAutoIds.ContainsKey($_.InstanceId) }) {
    if ($WifiIdSet.ContainsKey($d.InstanceId) -or $MsiOnlyGpuIds.ContainsKey($d.InstanceId)) { continue }
    if (-not $DryRun) {
        try {
            $msiP = "HKLM:\$($d.RegBase)\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties"
            $affP = "HKLM:\$($d.RegBase)\Device Parameters\Interrupt Management\Affinity Policy"
            $intSup = _interruptSupport $d.InstanceId
            if ($null -ne $intSup -and -not ($intSup -band 6)) { _warn "APPLY.SKIPAUTO.NOMSI: $($d.InstanceId) InterruptSupport=$intSup - left stock"; continue }
            _backupDevice $d
            $null = New-Item $msiP -Force -EA SilentlyContinue
            $null = New-Item $affP -Force -EA SilentlyContinue
            Set-ItemProperty $msiP -Name MSISupported -Value 1 -Type DWord -Force
            _removeZeroMessageLimit $msiP $d.InstanceId
            Set-ItemProperty $affP -Name DevicePriority -Value 2 -Type DWord -Force
            if ($d.Kind -notmatch 'NET') {
                Set-ItemProperty $affP -Name DevicePolicy -Value 0 -Type DWord -Force
                Remove-ItemProperty $affP -Name AssignmentSetOverride -EA SilentlyContinue
            }
            _log "APPLY.SKIPAUTO: $($d.InstanceId)"
        } catch { _err "APPLY.SKIPAUTO.FAIL: $($d.InstanceId): $_" }
    }
}

# Main assignments
foreach ($r in $Results) { _applyDevice $r }

# ──────────────────────────────────────────────
# ROLLBACK + POST-REBOOT CHECK (27.01)
# Interrupt changes only take effect after a reboot, so the health check runs at the
# next boot: any touched device that is no longer OK gets its original key restored.
# ──────────────────────────────────────────────
if (-not $DryRun -and $Script:BackupIndex.Count) {
    $indexFile   = Join-Path $Script:BackupDir 'index.json'
    $restorePs1  = Join-Path $Script:BackupDir 'RESTORE-INTERRUPTS.ps1'
    $checkPs1    = Join-Path $Script:BackupDir 'CHECK-INTERRUPTS.ps1'
    foreach ($f in $indexFile, $restorePs1, $checkPs1) { _newFile $f }   # never write through a planted link
    $Script:BackupIndex | ConvertTo-Json -Depth 3 | Set-Content -Path $indexFile -Encoding UTF8

    @'
# Restores the Interrupt Management keys saved by DEVICES-TWEAKER-AUTO.PS1.
# Usage: RESTORE-INTERRUPTS.ps1 [-InstanceId <id>,...]   (no argument = every device). Reboot afterwards.
param([string[]]$InstanceId)
$dir = Split-Path $MyInvocation.MyCommand.Path -Parent
$entries = Get-Content (Join-Path $dir 'index.json') -Raw | ConvertFrom-Json
foreach ($e in @($entries)) {
    if ($InstanceId -and $InstanceId -notcontains $e.InstanceId) { continue }
    & reg.exe delete "$($e.Key)" /f 2>&1 | Out-Null
    if ($e.File -and (Test-Path $e.File)) { & reg.exe import "$($e.File)" 2>&1 | Out-Null }
    Write-Host "[+] Restored: $($e.InstanceId)"
}
'@ | Set-Content -Path $restorePs1 -Encoding UTF8

    @'
# One-shot boot check: restores the interrupt settings of any touched device that failed to start.
$dir = Split-Path $MyInvocation.MyCommand.Path -Parent
$log = Join-Path $dir 'InterruptCheck.log'   # in the locked folder: SYSTEM never writes where a user can plant a link
Start-Sleep -Seconds 60
$entries = @(Get-Content (Join-Path $dir 'index.json') -Raw | ConvertFrom-Json)
$bad = @()
foreach ($e in $entries) {
    $dev = Get-PnpDevice -InstanceId $e.InstanceId -ErrorAction SilentlyContinue
    if ($dev -and $dev.Status -ne 'OK') { $bad += $e.InstanceId; Add-Content $log "$(Get-Date -f s) FAIL $($e.InstanceId) status=$($dev.Status) problem=$($dev.Problem)" }
}
if ($bad.Count) {
    & (Join-Path $dir 'RESTORE-INTERRUPTS.ps1') -InstanceId $bad
    Add-Content $log "$(Get-Date -f s) restored $($bad.Count) device(s), rebooting"
    & shutdown.exe /r /t 120 /c "LexBoosT OS: restoring interrupt settings for $($bad.Count) device(s)"
} else { Add-Content $log "$(Get-Date -f s) all $($entries.Count) device(s) OK" }
& schtasks.exe /Delete /TN 'LexBoosT\InterruptCheck' /F 2>&1 | Out-Null
'@ | Set-Content -Path $checkPs1 -Encoding UTF8

    & schtasks.exe /Create /TN 'LexBoosT\InterruptCheck' /SC ONSTART /RU SYSTEM /RL HIGHEST /F `
        /TR "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$checkPs1`"" 2>&1 | Out-Null
    _ok "BACKUP: $($Script:BackupIndex.Count) device key(s) saved to $Script:BackupDir (restore: RESTORE-INTERRUPTS.ps1); boot check scheduled"
}

# ──────────────────────────────────────────────
# NVIDIA GPU: RmForceEnableMSI - prerequisite for SpecCPU affinity
# ──────────────────────────────────────────────
$nvidiaGpu = $Devices | Where-Object { $_.Kind -eq 'GPU' -and $_.InstanceId -match 'VEN_10DE' -and -not $_.IsIntegratedGpu } | Select-Object -First 1
if ($nvidiaGpu) {
    if ($DryRun) { _log "DRYRUN: RmForceEnableMSI -> HKLM:\SYSTEM\CurrentControlSet\Services\nvlddmkm\Global\NVTweak" }
    else {
        try {
            $nvt = "HKLM:\SYSTEM\CurrentControlSet\Services\nvlddmkm\Global\NVTweak"
            $null = New-Item $nvt -Force -EA SilentlyContinue
            Set-ItemProperty $nvt -Name RmForceEnableMSI -Value 1 -Type DWord -Force
            _ok "NVIDIA GPU $($nvidiaGpu.InstanceId): RmForceEnableMSI=1 (MSI active -> SpecCPU affinity effective)"
        } catch { _err "NVIDIA.RMFORCEMSI.FAIL: $_" }
    }
} else {
    _log "NVIDIA GPU not detected - RmForceEnableMSI skipped"
}

# (PHASE 7 — Lock Interrupt Routing — REMOVED: forcing Interrupt Steering
#  Mode = 4 destabilized boot on some Windows builds / NVMe controllers.
#  Interrupt routing is left at Windows defaults, no opt-in offered.)

# ──────────────────────────────────────────────
# PHASE 8 ─ SUMMARY
# ──────────────────────────────────────────────
_info "=== SUMMARY ==="
Write-Host ""
Write-Host "============================================" -F Green
Write-Host "  DEVICE TWEAKER Auto-Optimization Complete" -F Green
Write-Host "============================================" -F Green
Write-Host ""
Write-Host "CPU: $($CpuInfo.Name)" -F Cyan
Write-Host "  P-cores: $($CpuInfo.PrimaryP.Count) ($($CpuInfo.PrimaryP -join ', '))"
if ($CpuInfo.PrimaryE.Count) { Write-Host "  E-cores: $($CpuInfo.PrimaryE.Count) ($($CpuInfo.PrimaryE -join ', '))" }
if ($CpuInfo.MultiCcd) { Write-Host "  3D V-Cache on one CCD: device interrupts on the CCD without V-Cache" -F Yellow }
Write-Host ""
Write-Host "Devices:" -F Cyan
Write-Host "  Scanned:         $($Devices.Count)"
Write-Host "  Affinity set:    $($Results.Count)" -F Green
Write-Host "  WiFi (MSI+Prio): $($WifiIdSet.Count)"
Write-Host "  iGPU (left stock): $($MsiOnlyGpuIds.Count)"
Write-Host "  Skipped:         $($SkipAutoIds.Count)"
Write-Host ""
foreach ($r in $Results) {
    Write-Host "  $($r.Device.Kind.PadRight(8)) $($r.Device.Name.Substring(0,[Math]::Min(40,$r.Device.Name.Length))) -> CPU $($r.LPs -join ',')" -F White
}
Write-Host ""
Write-Host "Log: $Script:LogPath" -F DarkGray
Write-Host ""
if ($DryRun) { Write-Host "*** DRY RUN - No changes written ***" -F Magenta }
Write-Host ""
Write-Host "============================================" -F Green

} catch {
    Write-Host ""
    Write-Host "============================================" -F Red
    Write-Host "  ERROR: $($_.Exception.Message)" -F Red
    Write-Host "  Line:  $($_.InvocationInfo.ScriptLineNumber)" -F Red
    Write-Host "  File:  $($_.InvocationInfo.ScriptName)" -F Red
    Write-Host "============================================" -F Red
    Write-Host ""
    _err "FATAL: $($_.Exception.Message)"
    _err "Stack: $($_.ScriptStackTrace)"
} finally {}

exit 0
