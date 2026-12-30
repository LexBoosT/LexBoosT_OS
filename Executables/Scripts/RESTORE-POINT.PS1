#Requires -Version 5.1
# ============================================================
# RESTORE-POINT.PS1
#
# First step of the playbook (custom.yml), before anything is changed:
#   1. System Restore point "Before LexBoosT OS <version>" on the system drive.
#      System Protection is often OFF on a fresh install: it is turned on for C:
#      (max 5 % of the drive). The 24 h limit between two restore points is lifted
#      for this one only (SystemRestorePointCreationFrequency, removed afterwards).
#   2. Pre-install snapshot in %ProgramData%\LexBoosTOS\Backups\PreInstall-<date>:
#      services start types, scheduled tasks state, active power plan, BCD store,
#      exports of the registry keys the playbook changes most. Used to undo a
#      category by hand or from INSTALLSOFTS. Never deleted by the playbook.
#
# Never blocks the installation: every step is best effort (ignoreErrors in YAML).
# ============================================================
param([string]$Version = '27.01')

$ErrorActionPreference = 'Continue'
function Write-Log { param([string]$Status, [string]$Message); Write-Host "[$Status] $Message" }

# ---------- 1. Restore point ----------
$srKey = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'
$hadFreq = $null
try {
    $drive = "$($env:SystemDrive)\"
    try { Enable-ComputerRestore -Drive $drive -ErrorAction Stop; Write-Log '+' "System Protection enabled on $drive" }
    catch { Write-Log '-' "Enable-ComputerRestore: $($_.Exception.Message)" }
    & vssadmin.exe Resize ShadowStorage /For=$env:SystemDrive /On=$env:SystemDrive /MaxSize=5% 2>$null | Out-Null

    $hadFreq = (Get-ItemProperty -Path $srKey -Name 'SystemRestorePointCreationFrequency' -ErrorAction SilentlyContinue).SystemRestorePointCreationFrequency
    New-Item -Path $srKey -Force -ErrorAction SilentlyContinue | Out-Null
    Set-ItemProperty -Path $srKey -Name 'SystemRestorePointCreationFrequency' -Value 0 -Type DWord -Force

    Checkpoint-Computer -Description "Before LexBoosT OS $Version" -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop
    Write-Log '+' "Restore point created: Before LexBoosT OS $Version"
} catch {
    Write-Log '-' "Restore point not created: $($_.Exception.Message)"
} finally {
    if ($null -eq $hadFreq) { Remove-ItemProperty -Path $srKey -Name 'SystemRestorePointCreationFrequency' -ErrorAction SilentlyContinue }
    else { Set-ItemProperty -Path $srKey -Name 'SystemRestorePointCreationFrequency' -Value $hadFreq -Type DWord -Force -ErrorAction SilentlyContinue }
}

# ---------- 2. Pre-install snapshot ----------
$dir = Join-Path $env:ProgramData ("LexBoosTOS\Backups\PreInstall-{0:yyyy-MM-dd_HH-mm}" -f (Get-Date))
try {
    New-Item -Path $dir -ItemType Directory -Force -ErrorAction Stop | Out-Null

    # Services: name -> Start (0-4) and DelayedAutostart, read from the registry (covers
    # drivers and per-user service templates, which Get-Service does not list).
    $svc = foreach ($k in Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Services' -ErrorAction SilentlyContinue) {
        $p = Get-ItemProperty -Path $k.PSPath -ErrorAction SilentlyContinue
        if ($null -ne $p.Start) {
            [pscustomobject]@{ Name = $k.PSChildName; Start = [int]$p.Start; DelayedAutostart = $p.DelayedAutostart }
        }
    }
    $svc | ConvertTo-Json -Depth 3 | Set-Content -Path (Join-Path $dir 'services.json') -Encoding UTF8

    $tasks = Get-ScheduledTask -ErrorAction SilentlyContinue |
        Select-Object @{n='Path';e={$_.TaskPath + $_.TaskName}}, @{n='State';e={[string]$_.State}}
    $tasks | ConvertTo-Json -Depth 3 | Set-Content -Path (Join-Path $dir 'scheduled-tasks.json') -Encoding UTF8

    (& powercfg.exe /getactivescheme) 2>$null | Set-Content -Path (Join-Path $dir 'power-active-scheme.txt') -Encoding UTF8
    & bcdedit.exe /export (Join-Path $dir 'bcd.bak') 2>$null | Out-Null

    $exports = [ordered]@{
        'session-manager.reg' = 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager'
        'graphicsdrivers.reg' = 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'
        'power.reg'           = 'HKLM\SYSTEM\CurrentControlSet\Control\Power'
        'priority.reg'        = 'HKLM\SYSTEM\CurrentControlSet\Control\PriorityControl'
        'tcpip.reg'           = 'HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters'
        'multimedia.reg'      = 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
        'policies.reg'        = 'HKLM\SOFTWARE\Policies'
        'ifeo.reg'            = 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options'
        'consentstore.reg'    = 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore'
    }
    foreach ($e in $exports.GetEnumerator()) {
        & reg.exe export $e.Value (Join-Path $dir $e.Key) /y 2>$null | Out-Null
    }
    Write-Log '+' "Pre-install snapshot saved: $dir"
} catch {
    Write-Log '-' "Pre-install snapshot failed: $($_.Exception.Message)"
}

# ---------- 3. LexBoosT Guardian pre-install snapshot ----------
# Reference state used at the end of the playbook to find exactly what it changed, so
# the post-update guard (LexBoosTGuardian.ps1) watches those settings and nothing else.
$guardian = Join-Path $PSScriptRoot '..\LexBoosTOS\Scripts\Guardian\LexBoosTGuardian.ps1'
if (Test-Path -LiteralPath $guardian) {
    try { & $guardian -Mode PreInstall } catch { Write-Log '-' "Guardian pre-install snapshot failed: $($_.Exception.Message)" }
} else { Write-Log '-' "Guardian not found: $guardian" }

$global:LASTEXITCODE = 0
exit 0
