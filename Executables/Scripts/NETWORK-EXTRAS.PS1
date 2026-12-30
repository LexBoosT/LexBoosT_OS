#Requires -RunAsAdministrator
#Requires -Version 5.1

$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference    = 'SilentlyContinue'

function Write-Log {
    param([string]$Status, [string]$Message)
    Write-Host "[$Status] $Message"
}

# -----------------------------------------------------------------------------
# 0. Targeted netsh settings (NO stack reset — preserves DNS + congestion provider)
#    Removed: netsh int ip reset (wipes DNS, requires reboot to take effect)
#    Removed: netsh winsock reset, ipv4/ipv6/tcp reset
# -----------------------------------------------------------------------------
Write-Log '+' 'Applying targeted netsh settings (DNS + congestion provider preserved)...'
netsh int tcp set security profiles=disabled | Out-Null
netsh int udp set global uro=enabled         | Out-Null
netsh int tcp set global timestamps=disabled| Out-Null

# -----------------------------------------------------------------------------
# 0b. Disable unused bindings (live apply - no device removal; pnputil
#     /remove-device + /scan-devices removed: it recreated the interface
#     config of every NIC and wiped manually configured DNS servers)
# -----------------------------------------------------------------------------
try {
    Disable-NetAdapterBinding -Name '*' -ComponentID 'vmware_bridge','ms_lldp','ms_lltdio','ms_implat','ms_rspndr' -ErrorAction SilentlyContinue
    # SMB client + file/printer sharing bindings KEPT (NAS, shared folders, network printers).
    # Older versions unbound them: re-enabled on upgrade.
    Enable-NetAdapterBinding -Name '*' -ComponentID 'ms_msclient','ms_server' -ErrorAction SilentlyContinue
} catch {}

# -----------------------------------------------------------------------------
# 0c. Disable NetBT/NetBIOS/LMHOSTS via reg.exe (migrated from network.yml)
# -----------------------------------------------------------------------------
Write-Log '+' 'Disabling NetBT / NetBIOS / LMHOSTS...'
$netbtPath = 'HKLM:\SYSTEM\CurrentControlSet\Services\NetBT'
$netbtParams = "$netbtPath\Parameters"
foreach ($p in $netbtPath, $netbtParams) {
    if (-not (Test-Path $p)) { New-Item -Path $p -Force | Out-Null }
}
Set-ItemProperty -Path $netbtPath      -Name 'Start'         -Value 4 -Type DWord -Force
Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\NetBIOS' -Name 'Start' -Value 4 -Type DWord -Force
Set-ItemProperty -Path $netbtParams    -Name 'EnableLMHOSTS' -Value 0 -Type DWord -Force
Get-ChildItem "$netbtParams\Interfaces" -ErrorAction SilentlyContinue | ForEach-Object {
    try { Set-ItemProperty -Path $_.PSPath -Name 'NetbiosOptions' -Value 2 -Type DWord -Force -ErrorAction Stop } catch {}
}

# -----------------------------------------------------------------------------
# 1. Per-adapter low-latency NIC settings (RSS handled by NIC-TWEAKS.PS1)
# -----------------------------------------------------------------------------
# Include DISCONNECTED adapters too: the advanced-property settings below are stored
# in the driver/registry and do not require a live link. Selecting only Status=Up
# silently skipped wired Ethernet when the cable was unplugged during deployment
# (e.g. deploying over Wi-Fi) — the adapter exists, its TCP/IP key exists, it just
# has no link. Exclude only virtual/wireless categories.
$adapters = Get-NetAdapter -Physical -ErrorAction SilentlyContinue |
    Where-Object { $_.PhysicalMediaType -eq '802.3' }

foreach ($nic in $adapters) {
    $name = $nic.Name
    Write-Log '+' "Tuning adapter: $name"

    $advancedProps = @(
        @{ Keyword='*InterruptModeration';     Value=0;    Name='Interrupt Moderation' },
        @{ Keyword='*FlowControl';             Value=0;    Name='Flow Control' },
        @{ Keyword='*EEE';                     Value=0;    Name='Energy-Efficient Ethernet' },
        @{ Keyword='EnableGreenEthernet';      Value=0;    Name='Green Ethernet' },
        @{ Keyword='PowerSavingMode';          Value=0;    Name='Power Saving Mode' },
        @{ Keyword='UseInterruptSteering';     Value=0;    Name='Interrupt Steering' },
        @{ Keyword='*JumboPacket';             Value=1514; Name='Jumbo Packet' },
        @{ Keyword='DisableLLDP';              Value=1;    Name='Disable LLDP' },
        @{ Keyword='*HeaderDataSplit';         Value=1;    Name='Header Data Split' },
        @{ Keyword='HDSplitAlways';            Value=1;    Name='Header Data Split Always' }
    )

    foreach ($prop in $advancedProps) {
        try {
            $current = Get-NetAdapterAdvancedProperty -Name $name -RegistryKeyword $prop.Keyword -ErrorAction Stop
            if ($current) {
                Set-NetAdapterAdvancedProperty -Name $name -RegistryKeyword $prop.Keyword -RegistryValue $prop.Value -ErrorAction Stop
                Write-Log '+' "  $($prop.Name) set to $($prop.Value)"
            }
        } catch {
            # property not supported by adapter, ignore
        }
    }
}

# -----------------------------------------------------------------------------
# 2. Checksum offloads and LSO back on (older versions forced them to 0)
# -----------------------------------------------------------------------------
# Microsoft advises enabling these static offloads for the lowest latency.
# Source: https://learn.microsoft.com/en-us/windows-server/networking/technologies/network-subsystem/net-sub-performance-tuning-nics
# Only the Intel/Realtek adapters the playbook tunes, and only values still at 0:
#   - setting declared by the driver (Ndi\params): set to its enabled value;
#   - setting not declared: the DWORD left by the playbook is deleted.
# Written to the registry, without an adapter restart: takes effect after the reboot.
Write-Log '+' 'Re-enabling checksum offloads and LSO...'
$offloads = [ordered]@{}
foreach ($star in '*', '') {
    foreach ($suffix in '', 'IPv4', 'IPv6') {
        foreach ($protocol in 'IP', 'TCP', 'UDP', 'TCPUDP') {
            $offloads["$star${protocol}ChecksumOffload$suffix"] = '3'   # 3 = Rx & Tx
        }
    }
    foreach ($lso in 'LsoV1IPv4', 'LsoV2IPv4', 'LsoV2IPv6') { $offloads["$star$lso"] = '1' }
}
$nicClass = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4D36E972-E325-11CE-BFC1-08002BE10318}'
$nicKeys = Get-ChildItem $nicClass -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^\d{4}$' }
foreach ($nic in (Get-NetAdapter -Physical -ErrorAction SilentlyContinue)) {
    if ("$($nic.Manufacturer) $($nic.InterfaceDescription) $($nic.PnPDeviceID)" -notmatch 'Intel|Realtek|VEN_8086|VEN_10EC') { continue }
    $key = $nicKeys | Where-Object { $_.GetValue('NetCfgInstanceId') -eq $nic.InterfaceGuid } | Select-Object -First 1
    if (-not $key) { continue }
    try { $writable = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey(($key.Name -replace '^HKEY_LOCAL_MACHINE\\', ''), $true) } catch { $writable = $null }
    if (-not $writable) { Write-Log '-' "  $($nic.Name): registry key not writable, skipped"; continue }
    foreach ($keyword in $offloads.Keys) {
        if ("$($key.GetValue($keyword))" -ne '0') { continue }
        try {
            # -LiteralPath / .NET names: the '*' of the keywords must not act as a wildcard
            if (Test-Path -LiteralPath "$($key.PSPath)\Ndi\params\$keyword") {
                $enum = Get-Item -LiteralPath "$($key.PSPath)\Ndi\params\$keyword\enum" -ErrorAction SilentlyContinue
                if ($enum -and $enum.GetValueNames() -contains $offloads[$keyword]) {
                    $writable.SetValue($keyword, $offloads[$keyword], [Microsoft.Win32.RegistryValueKind]::String)
                    Write-Log '+' "  $($nic.Name): $keyword = $($offloads[$keyword])"
                } else {
                    Write-Log '-' "  $($nic.Name): $keyword skipped, value $($offloads[$keyword]) not offered by the driver"
                }
            } elseif ($key.GetValueKind($keyword) -eq 'DWord') {
                $writable.DeleteValue($keyword)
                Write-Log '+' "  $($nic.Name): $keyword not declared by the driver, leftover deleted"
            } else {
                Write-Log '-' "  $($nic.Name): $keyword not declared by the driver, skipped"
            }
        } catch {
            Write-Log '-' "  $($nic.Name): $keyword failed: $_"
        }
    }
    $writable.Close()
}

# -----------------------------------------------------------------------------
# 3. Per-adapter NetBIOS and LMHOSTS disable
# -----------------------------------------------------------------------------
Write-Log '+' 'Disabling NetBIOS over TCP/IP and LMHOSTS lookup per adapter...'
$interfaces = Get-WmiObject Win32_NetworkAdapterConfiguration -Filter "IPEnabled='True'" -ErrorAction SilentlyContinue
foreach ($nic in $interfaces) {
    try {
        $nic.SetTcpipNetbios(2) | Out-Null
        $guid = $nic.SettingID
        $regPath = "HKLM:\SYSTEM\CurrentControlSet\Services\NetBT\Parameters\Interfaces\Tcpip_$guid"
        if (Test-Path $regPath) {
            Set-ItemProperty -Path $regPath -Name "NetbiosOptions" -Value 2 -Type DWord -Force
            Set-ItemProperty -Path $regPath -Name "EnableLMHosts" -Value 0 -Type DWord -Force
        }
    } catch {
        Write-Log '-' "Failed to disable NetBIOS/LMHOSTS on adapter: $_"
    }
}

# -----------------------------------------------------------------------------
# 4. Global NetBIOS / LMHOSTS fallback
# -----------------------------------------------------------------------------
try {
    Set-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Services\NetBT\Parameters" -Name "EnableLMHosts" -Value 0 -Type DWord -Force
    Write-Log '+' 'Global LMHOSTS lookup disabled'
} catch {
    Write-Log '-' 'Failed to disable global LMHOSTS'
}

# -----------------------------------------------------------------------------
# 5. Network QoS: reserve bandwidth for gaming traffic if supported
# -----------------------------------------------------------------------------
try {
    if (-not (Get-NetQosPolicy -Name 'Gaming' -ErrorAction SilentlyContinue)) {
        New-NetQosPolicy -Name 'Gaming' -AppPathNameMatchCondition 'game*.exe' -IPProtocol UDP -ThrottleRateActionBitsPerSecond 0 -ErrorAction SilentlyContinue | Out-Null
        Write-Log '+' 'Gaming QoS policy created'
    }
} catch {
    Write-Log '-' 'QoS policy creation skipped'
}

# -----------------------------------------------------------------------------
# 6. Disable SMB 1.0 protocol
# -----------------------------------------------------------------------------
Write-Log '+' 'Disabling SMB 1.0 protocol...'
try {
    # Server-side disable (works immediately, no reboot)
    Set-SmbServerConfiguration -EnableSMB1Protocol $false -Force -ErrorAction Stop
    Write-Log '+' 'SMB 1.0 server disabled'
} catch {
    Write-Log '-' "Could not disable SMB 1.0 server: $_"
}

try {
    # Client-side disable via registry
    $smbClientPath = 'HKLM:\SYSTEM\CurrentControlSet\Services\LanmanWorkstation\Parameters'
    if (-not (Test-Path $smbClientPath)) { New-Item -Path $smbClientPath -Force | Out-Null }
    Set-ItemProperty -Path $smbClientPath -Name 'DisableSMB1_Protocol' -Value 1 -Type DWord -Force
    Write-Log '+' 'SMB 1.0 client disabled'
} catch {
    Write-Log '-' "Could not disable SMB 1.0 client: $_"
}

# -----------------------------------------------------------------------------
# 7. Optimize LanmanServer for low-latency file sharing
# -----------------------------------------------------------------------------
Write-Log '+' 'Optimizing LanmanServer parameters...'
try {
    $srvParams = 'HKLM:\SYSTEM\CurrentControlSet\Services\LanmanServer\Parameters'
    if (-not (Test-Path $srvParams)) { New-Item -Path $srvParams -Force | Out-Null }

    # Size=3 optimizes server for file sharing throughput/latency
    Set-ItemProperty -Path $srvParams -Name 'Size' -Value 3 -Type DWord -Force

    # Disable strict name checking for faster name resolution
    Set-ItemProperty -Path $srvParams -Name 'DisableStrictNameChecking' -Value 1 -Type DWord -Force

    Write-Log '+' 'LanmanServer optimized'
} catch {
    Write-Log '-' "Could not optimize LanmanServer: $_"
}

# 8. Automatic Maintenance is NOT disabled anymore (see systemservices.yml): it runs
#    the .NET NGEN queue, WinSxS cleanup and search index upkeep, at night, without wake.

Write-Log '+' 'Network extras applied.'
exit 0

