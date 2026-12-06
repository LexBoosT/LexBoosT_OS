# ============================================================================
# DETECT-DEVICE-PROFILE.PS1
# Single source of truth for "laptop or desktop" for the whole playbook.
#
# Runs once at the very beginning of the installation (setup.yml) and writes:
#   HKLM\SOFTWARE\LexBoosTOS\IsLaptop     (DWORD 1 = laptop / tablet / battery, 0 = desktop)
#   HKLM\SOFTWARE\LexBoosTOS\IsVM         (DWORD 1 = virtual machine)
#   HKLM\SOFTWARE\LexBoosTOS\ProfileReason (string, why this profile was chosen)
#
# Every other script reads IsLaptop first (Get-LexIsLaptop pattern) and only falls
# back to its own detection when the value is missing. No user interaction.
# ============================================================================
$ErrorActionPreference = 'SilentlyContinue'

$isLaptop = $false
$reasons  = @()

# 1. Chassis type (SMBIOS). Portable / Laptop / Notebook / Hand Held / Sub Notebook /
#    Tablet / Convertible / Detachable / Lunch box, etc.
$mobileChassis = @(8, 9, 10, 11, 12, 13, 14, 18, 21, 30, 31, 32)
try {
    $chassis = (Get-CimInstance -ClassName Win32_SystemEnclosure -ErrorAction Stop).ChassisTypes
    $hit = @($chassis | Where-Object { $mobileChassis -contains $_ })
    if ($hit.Count -gt 0) { $isLaptop = $true; $reasons += "chassis=$($hit -join ',')" }
} catch { }

# 2. PC system type (2 = Mobile, 8 = Slate)
try {
    $cs = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop
    if ($cs.PCSystemType -eq 2 -or $cs.PCSystemTypeEx -in @(2, 8)) {
        $isLaptop = $true; $reasons += "PCSystemType=$($cs.PCSystemType)/$($cs.PCSystemTypeEx)"
    }
} catch { }

# 3. A system battery is present (UPS batteries are not exposed as Win32_Battery)
try {
    if (Get-CimInstance -ClassName Win32_Battery -ErrorAction Stop) { $isLaptop = $true; $reasons += 'battery' }
} catch { }

# Virtual machine (power tweaks are pointless there)
$isVM = $false
try {
    $model = "$($cs.Manufacturer) $($cs.Model)"
    if ($model -match 'VMware|VirtualBox|Virtual Machine|QEMU|KVM|Xen|Parallels|Hyper-V') { $isVM = $true }
} catch { }

if (-not $isLaptop) { $reasons += 'no mobile chassis, no battery' }

$key = 'HKLM:\SOFTWARE\LexBoosTOS'
if (-not (Test-Path $key)) { New-Item -Path $key -Force | Out-Null }
Set-ItemProperty -Path $key -Name 'IsLaptop' -Value ([int]$isLaptop) -Type DWord -Force
Set-ItemProperty -Path $key -Name 'IsVM' -Value ([int]$isVM) -Type DWord -Force
Set-ItemProperty -Path $key -Name 'ProfileReason' -Value ($reasons -join '; ') -Type String -Force

$profileName = if ($isLaptop) { 'LAPTOP (battery-aware)' } else { 'DESKTOP (max performance)' }
Write-Host "[+] Device profile: $profileName - $($reasons -join '; ')"
if ($isVM) { Write-Host '[+] Virtual machine detected' }
exit 0
