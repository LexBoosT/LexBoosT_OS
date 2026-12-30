#Requires -Version 5.1
# ============================================================
# LexBoosTGuardian.ps1 - keeps the LexBoosT OS settings after Windows updates
#
# Windows updates are NEVER blocked or delayed by this script: no version lock,
# no deferral, no optional-content policy. It only puts back, AFTER an update,
# what the update reverted among the settings the playbook changed.
#
# What is watched ("managed" items) is not a hand-written list. Two sources, merged:
#   1. the difference between a snapshot taken before the playbook changed anything
#      (-Mode PreInstall, from RESTORE-POINT.PS1) and one taken at the end of the
#      playbook (-Mode Install): catches what scripts computed at run time;
#   2. managed-manifest.json (next to this script, generated from the playbook by
#      tools\lint_playbook.py --manifest): every machine value the playbook declares.
#      A declared value is managed when its current value is one of the declared
#      data, so it also works when the system was already tweaked (playbook upgrade,
#      re-run) and the pre-install snapshot sees no difference, and it never adopts
#      a value an option or a hardware check left untouched.
# Managed items:
#   - machine registry values under the watched roots below (service start types
#     included: a service is the "Start" value of its key);
#   - scheduled tasks the playbook disabled;
#   - inbox apps the playbook deprovisioned (re-provisioned by a feature update).
#
# Modes:
#   PreInstall  snapshot before the playbook (state\pre.json)
#   Install     snapshot after the playbook, compute the managed items, register
#               the "\LexBoosT\Guardian" task (SYSTEM: at startup + when Windows
#               Update starts installing). Re-running it (playbook upgrade) MERGES
#               the managed items with the existing ones.
#   Run         (task) Windows build unchanged -> refresh the baseline from the
#               current values, so a setting changed later by the user is kept.
#               Build changed (cumulative or feature update) -> restore every
#               managed item the update changed back to its baseline.
#   Uninstall   remove the task (state and logs are kept).
#   Apply       (LexBoosT Tweaks & Tools, elevated) restore what an update reverted and that
#               is waiting in pending.json (see "Ask" below).
#   Dismiss     (same) accept the changes made by the update: they become the new baseline.
#
# Settings (settings.json, next to state.json): { "Mode": "Ask" | "Auto" }, "Ask" when absent.
#   Auto  the Run mode restores what an update reverted at once (original behaviour).
#   Ask   the Run mode restores nothing: it writes pending.json (what changed, baseline and
#         current value) and LexBoosT Tweaks & Tools tells the user, who picks Apply or
#         Dismiss. While pending.json exists the baseline is not refreshed.
#
# Files: %SystemRoot%\LexBoosTOS\Guardian\state.json, pre.json
#        %SystemRoot%\LexBoosTOS\Guardian\Logs\Guardian-<date>.log (20 most recent kept)
# The state is read by a SYSTEM task and drives HKLM writes: it lives in a folder only
# SYSTEM and Administrators can write to (NOT under ProgramData, where standard users can
# create files), and only ids under the watched roots / service keys, or listed in the
# installed manifest (same protected folder tree), are ever restored.
# Per-user (HKCU) settings are not handled here: updates migrate user hives as is.
# ============================================================
[CmdletBinding()]
param(
    [ValidateSet('PreInstall', 'Install', 'Run', 'Uninstall', 'Apply', 'Dismiss')]
    [string]$Mode = 'Run'
)

$ErrorActionPreference = 'Continue'
$GuardianDir = Join-Path $env:SystemRoot 'LexBoosTOS\Guardian'
$StatePath   = Join-Path $GuardianDir 'state.json'
$PrePath     = Join-Path $GuardianDir 'pre.json'
$SettingsPath = Join-Path $GuardianDir 'settings.json'
$PendingPath = Join-Path $GuardianDir 'pending.json'
$LogDir      = Join-Path $GuardianDir 'Logs'
$InstallDir  = Join-Path $env:SystemRoot 'LexBoosTOS\Scripts\Guardian'
$ManifestName = 'managed-manifest.json'
$script:ManifestIds = $null   # ids allowed by the installed manifest (lazy, see Test-AllowedId)
$TaskPath    = '\LexBoosT\'
$TaskName    = 'Guardian'

# Watched machine registry roots (relative to HKLM). Recurse = $true includes subkeys;
# Names, when set, limits the values read to those names.
$WatchedRoots = @(
    @{ Path = 'SOFTWARE\Policies'; Recurse = $true }
    @{ Path = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Policies'; Recurse = $true }
    # Priority 8 = user overrides (ViVeTool, LOW-LATENCY-PROFILE). The other priorities are
    # Windows' own feature staging, rewritten by every update: never watched.
    @{ Path = 'SYSTEM\CurrentControlSet\Control\FeatureManagement\Overrides\8'; Recurse = $true }
    @{ Path = 'SYSTEM\CurrentControlSet\Control\Session Manager'; Recurse = $true }
    @{ Path = 'SYSTEM\CurrentControlSet\Control\GraphicsDrivers'; Recurse = $false }
    @{ Path = 'SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Power'; Recurse = $false }
    @{ Path = 'SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Scheduler'; Recurse = $false }
    @{ Path = 'SYSTEM\CurrentControlSet\Control\Power'; Recurse = $false }
    @{ Path = 'SYSTEM\CurrentControlSet\Control\Power\PowerThrottling'; Recurse = $false }
    @{ Path = 'SYSTEM\CurrentControlSet\Control\PriorityControl'; Recurse = $false }
    @{ Path = 'SYSTEM\CurrentControlSet\Control\CrashControl'; Recurse = $false }
    @{ Path = 'SYSTEM\CurrentControlSet\Control\FileSystem'; Recurse = $false }
    @{ Path = 'SYSTEM\CurrentControlSet\Control\Remote Assistance'; Recurse = $false }
    @{ Path = 'SYSTEM\CurrentControlSet\Control\WMI\Autologger'; Recurse = $true; Names = @('Start', 'Enabled') }
    @{ Path = 'SYSTEM\CurrentControlSet\Services\Tcpip\Parameters'; Recurse = $false }
    @{ Path = 'SYSTEM\CurrentControlSet\Services\AFD\Parameters'; Recurse = $false }
    @{ Path = 'SYSTEM\CurrentControlSet\Services\LanmanServer\Parameters'; Recurse = $false }
    @{ Path = 'SYSTEM\CurrentControlSet\Services\LanmanWorkstation\Parameters'; Recurse = $false }
    @{ Path = 'SYSTEM\CurrentControlSet\Services\Dnscache\Parameters'; Recurse = $false }
    @{ Path = 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'; Recurse = $true }
    @{ Path = 'SOFTWARE\Microsoft\Windows\Dwm'; Recurse = $false }
    @{ Path = 'SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore'; Recurse = $true }
    @{ Path = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer'; Recurse = $false }
)
# Subkeys never watched (caches, runtime state, hardware-dependent data).
$ExcludedKeys = @(
    'SYSTEM\CurrentControlSet\Control\Session Manager\AppCompatCache'
    'SYSTEM\CurrentControlSet\Control\Session Manager\KnownDLLs'
    'SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management\StoreParameters'
    'SYSTEM\CurrentControlSet\Control\Session Manager\Power\EnergyEstimation'
)
# Values never watched (counters, timestamps, pending operations).
$ExcludedValueNames = @('BootId', 'BaseTime', 'PendingFileRenameOperations', 'PendingFileRenameOperations2',
                        'LastBootSucceeded', 'LastBootShutdown', 'AvailableBootTime', 'Guid', 'MaxFileSize',
                        'GlobalAssocChangedCounter', 'LastSetTime', 'LastUsedTimeStart', 'LastUsedTimeStop')
$MaxBinaryBytes = 256

# ---------------------------------------------------------------- helpers
function Initialize-SecureDir([string]$Path) {
    # SYSTEM + Administrators full control, Users read; inheritance off (no Users write ACE).
    if (-not (Test-Path -LiteralPath $Path)) { New-Item -Path $Path -ItemType Directory -Force | Out-Null }
    $acl = New-Object System.Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection($true, $false)
    $inh = [System.Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'
    $none = [System.Security.AccessControl.PropagationFlags]::None
    foreach ($sid in 'S-1-5-18', 'S-1-5-32-544') {
        $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule(
            (New-Object System.Security.Principal.SecurityIdentifier $sid), 'FullControl', $inh, $none, 'Allow')))
    }
    $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule(
        (New-Object System.Security.Principal.SecurityIdentifier 'S-1-5-32-545'), 'ReadAndExecute', $inh, $none, 'Allow')))
    $acl.SetOwner((New-Object System.Security.Principal.SecurityIdentifier 'S-1-5-32-544'))
    Set-Acl -LiteralPath $Path -AclObject $acl
}

function Test-TrustedFile([string]$Path) {
    # Owner must be SYSTEM, Administrators or TrustedInstaller before a SYSTEM task trusts it.
    try {
        $owner = (Get-Acl -LiteralPath $Path).GetOwner([System.Security.Principal.SecurityIdentifier]).Value
        return ($owner -in 'S-1-5-18', 'S-1-5-32-544', 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')
    } catch { return $false }
}

function Read-Manifest([string]$Path, [switch]$RequireTrusted) {
    # What the playbook declares:
    #   Values = @{ Id = 'SOFTWARE\...|Name'; Data = @('DWord|0', ...) }
    #   Tasks  = @{ Path = '\Microsoft\...\Name'; Want = 'Disabled' | 'Absent' }
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    if ($RequireTrusted -and -not (Test-TrustedFile $Path)) { Write-GLog '-' "Ignored $Path : not owned by SYSTEM/Administrators"; return $null }
    try { return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { return $null }
}

function Get-TaskByPath([string]$Path) {
    $i = $Path.LastIndexOf('\')
    return Get-ScheduledTask -TaskPath $Path.Substring(0, $i + 1) -TaskName $Path.Substring($i + 1) -ErrorAction SilentlyContinue
}

function Test-AllowedId([string]$Id) {
    $path = $Id.Substring(0, [Math]::Max(0, $Id.LastIndexOf('|')))
    if ($path -match '^SYSTEM\\CurrentControlSet\\Services\\[^\\]+$' -and $Id -match '\|(Start|DelayedAutostart)$') { return $true }
    foreach ($r in $WatchedRoots) {
        if ($path -eq $r.Path -or ($r.Recurse -and $path.StartsWith("$($r.Path)\", [StringComparison]::OrdinalIgnoreCase))) { return $true }
    }
    # Values declared by the playbook (installed manifest, in the protected Windows folder).
    if ($null -eq $script:ManifestIds) {
        $script:ManifestIds = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        $man = Read-Manifest (Join-Path $InstallDir $ManifestName) -RequireTrusted
        if ($man) { foreach ($m in @($man.Values)) { [void]$script:ManifestIds.Add([string]$m.Id) } }
    }
    return $script:ManifestIds.Contains($Id)
}

function Write-GLog {
    param([string]$Status, [string]$Message)
    $line = '{0:yyyy-MM-dd HH:mm:ss} [{1}] {2}' -f (Get-Date), $Status, $Message
    Write-Host $line
    try {
        if (-not (Test-Path -LiteralPath $LogDir)) { Initialize-SecureDir $GuardianDir; New-Item -Path $LogDir -ItemType Directory -Force | Out-Null }
        Add-Content -LiteralPath (Join-Path $LogDir ('Guardian-{0:yyyy-MM-dd}.log' -f (Get-Date))) -Value $line -Encoding UTF8
    } catch { }
}

function Get-BuildId {
    $cv = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
    return '{0}.{1}' -f $cv.CurrentBuild, $cv.UBR
}

function ConvertTo-Hashtable {
    # ConvertFrom-Json gives PSCustomObjects in Windows PowerShell 5.1: back to hashtables.
    param($Object)
    $h = @{}
    if ($null -ne $Object) { foreach ($p in $Object.PSObject.Properties) { $h[$p.Name] = $p.Value } }
    return $h
}

function Read-Json([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    if (-not (Test-TrustedFile $Path)) { Write-GLog '-' "Ignored $Path : not owned by SYSTEM/Administrators"; return $null }
    try { return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { return $null }
}

function Save-Json($Object, [string]$Path) {
    Initialize-SecureDir $GuardianDir
    $tmp = "$Path.tmp"
    $Object | ConvertTo-Json -Depth 6 -Compress | Set-Content -LiteralPath $tmp -Encoding UTF8
    Move-Item -LiteralPath $tmp -Destination $Path -Force
}

# A registry value as "<Kind>|<data>" (data of binary values in base64, of multi-strings
# joined with a NUL). "Absent" = the value does not exist.
function Format-RegData([Microsoft.Win32.RegistryKey]$Key, [string]$Name) {
    $kind = $Key.GetValueKind($Name)
    $data = $Key.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    switch ($kind) {
        'Binary'      { if ($data.Length -gt $MaxBinaryBytes) { return $null }; return "Binary|$([Convert]::ToBase64String([byte[]]$data))" }
        'MultiString' { return "MultiString|$([string]::Join([char]0, [string[]]$data))" }
        'DWord'       { return "DWord|$([BitConverter]::ToUInt32([BitConverter]::GetBytes([int32]$data), 0))" }
        'QWord'       { return "QWord|$([BitConverter]::ToUInt64([BitConverter]::GetBytes([int64]$data), 0))" }
        'String'      { return "String|$data" }
        'ExpandString'{ return "ExpandString|$data" }
        default       { return $null }   # REG_NONE and others: not watched
    }
}

function Test-Excluded([string]$KeyPath) {
    foreach ($x in $ExcludedKeys) {
        if ($KeyPath -eq $x -or $KeyPath.StartsWith("$x\", [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

function Add-KeyValues([hashtable]$Map, [string]$KeyPath, [bool]$Recurse, [string[]]$Names) {
    if (Test-Excluded $KeyPath) { return }
    $key = $null
    try { $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($KeyPath, $false) } catch { return }
    if ($null -eq $key) { return }
    try {
        foreach ($n in $key.GetValueNames()) {
            if ($n -eq '' -or $ExcludedValueNames -contains $n) { continue }
            if ($Names -and $Names -notcontains $n) { continue }
            try { $d = Format-RegData $key $n } catch { $d = $null }
            if ($null -ne $d) { $Map["$KeyPath|$n"] = $d }
        }
        if ($Recurse) { foreach ($s in $key.GetSubKeyNames()) { Add-KeyValues $Map "$KeyPath\$s" $true $Names } }
    } finally { $key.Close() }
}

function Get-Snapshot {
    $values = @{}
    foreach ($r in $WatchedRoots) { Add-KeyValues $values $r.Path $r.Recurse $r.Names }
    # Service start types (per-user service instances "<name>_<luid>" excluded: they change at each logon).
    $svcRoot = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Services', $false)
    foreach ($s in $svcRoot.GetSubKeyNames()) {
        if ($s -match '_[0-9a-fA-F]{4,8}$') { continue }
        $k = $svcRoot.OpenSubKey($s, $false)
        if ($null -eq $k) { continue }
        foreach ($n in 'Start', 'DelayedAutostart') {
            if ($k.GetValueNames() -contains $n) {
                $d = Format-RegData $k $n
                if ($null -ne $d) { $values["SYSTEM\CurrentControlSet\Services\$s|$n"] = $d }
            }
        }
        $k.Close()
    }
    $svcRoot.Close()

    $tasks = @{}
    foreach ($t in (Get-ScheduledTask -ErrorAction SilentlyContinue)) { $tasks[$t.TaskPath + $t.TaskName] = [string]$t.State }

    $deprov = @()
    $dk = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SOFTWARE\Microsoft\Windows\CurrentVersion\Appx\AppxAllUserStore\Deprovisioned', $false)
    if ($dk) { $deprov = @($dk.GetSubKeyNames()); $dk.Close() }

    return @{ Build = (Get-BuildId); Values = $values; Tasks = $tasks; Deprovisioned = $deprov }
}

function Get-CurrentRegData([string]$Id) {
    $i = $Id.LastIndexOf('|')
    $path = $Id.Substring(0, $i); $name = $Id.Substring($i + 1)
    $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($path, $false)
    if ($null -eq $key) { return 'Absent' }
    try {
        if ($key.GetValueNames() -notcontains $name) { return 'Absent' }
        $d = Format-RegData $key $name
        if ($null -eq $d) { return 'Absent' }
        return $d
    } finally { $key.Close() }
}

function Set-RegData([string]$Id, [string]$Data) {
    $i = $Id.LastIndexOf('|')
    $path = $Id.Substring(0, $i); $name = $Id.Substring($i + 1)
    $sep = $Data.IndexOf('|')
    $kind = if ($sep -ge 0) { $Data.Substring(0, $sep) } else { $Data }
    $raw  = if ($sep -ge 0) { $Data.Substring($sep + 1) } else { '' }
    try {
        if ($kind -eq 'Absent') {
            $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($path, $true)
            if ($key) { $key.DeleteValue($name, $false); $key.Close() }
            return $true
        }
        $value = switch ($kind) {
            'DWord'       { [BitConverter]::ToInt32([BitConverter]::GetBytes([uint32]$raw), 0) }
            'QWord'       { [BitConverter]::ToInt64([BitConverter]::GetBytes([uint64]$raw), 0) }
            'Binary'      { [Convert]::FromBase64String($raw) }
            'MultiString' { [string[]]($raw -split [char]0) }
            default       { $raw }
        }
        $key = [Microsoft.Win32.Registry]::LocalMachine.CreateSubKey($path)
        $key.SetValue($name, $value, [Microsoft.Win32.RegistryValueKind]$kind)
        $key.Close()
        return $true
    } catch {
        # Keys owned by TrustedInstaller (some services): retry through MinSudo when shipped.
        $minSudo = Join-Path $env:SystemRoot 'LexBoosTOS\Utilities\MinSudo.exe'
        $safe = -not ("$path$name$raw" -match '["\r\n]')
        if ($safe -and (Test-Path -LiteralPath $minSudo) -and $kind -in 'DWord', 'String', 'ExpandString', 'Absent') {
            # reg.exe started directly (no cmd.exe): no shell parsing of the data.
            $t = @{ DWord = 'REG_DWORD'; String = 'REG_SZ'; ExpandString = 'REG_EXPAND_SZ' }[$kind]
            $regExe = Join-Path $env:SystemRoot 'System32\reg.exe'
            $regArgs = if ($kind -eq 'Absent') { "delete `"HKLM\$path`" /v `"$name`" /f" }
                       else { "add `"HKLM\$path`" /v `"$name`" /t $t /d `"$raw`" /f" }
            $p = Start-Process -FilePath $minSudo -ArgumentList "--NoLogo --TrustedInstaller --Privileged `"$regExe`" $regArgs" -Wait -PassThru -WindowStyle Hidden
            if ($p.ExitCode -eq 0 -and (Get-CurrentRegData $Id) -eq $Data) { return $true }
        }
        Write-GLog '-' "Cannot write HKLM\$path\$name : $($_.Exception.Message)"
        return $false
    }
}

function Test-RebootPending {
    foreach ($k in 'SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending',
                   'SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') {
        $x = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($k, $false)
        if ($x) { $x.Close(); return $true }
    }
    return $false
}

function Register-GuardianTask {
    $script = Join-Path $InstallDir 'LexBoosTGuardian.ps1'
    $action = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" `
        -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$script`" -Mode Run"
    $boot = New-ScheduledTaskTrigger -AtStartup
    $boot.Delay = 'PT1M'
    # Windows Update "installation started" (System log, WindowsUpdateClient event 43):
    # last baseline refresh right before an update changes anything.
    $cls = Get-CimClass -ClassName MSFT_TaskEventTrigger -Namespace 'Root/Microsoft/Windows/TaskScheduler'
    $wu = New-CimInstance -CimClass $cls -ClientOnly
    $wu.Enabled = $true
    $wu.Subscription = '<QueryList><Query Id="0" Path="System"><Select Path="System">*[System[Provider[@Name=''Microsoft-Windows-WindowsUpdateClient''] and EventID=43]]</Select></Query></QueryList>'
    $principal = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable `
        -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 15)
    Register-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -Action $action -Trigger @($boot, $wu) `
        -Principal $principal -Settings $settings -Description 'LexBoosT OS: puts back the LexBoosT settings a Windows update reverted. Never blocks or delays updates.' `
        -Force -ErrorAction Stop | Out-Null
}

function Get-GuardianMode {
    # "Ask" unless settings.json (trusted owner) says "Auto".
    $s = Read-Json $SettingsPath
    if ($s -and [string]$s.Mode -eq 'Auto') { return 'Auto' }
    return 'Ask'
}

# What differs from the baseline right now (registry values, managed tasks enabled again,
# deprovisioned apps that are back). Computed from state.json, never from pending.json.
function Get-Drift($State) {
    $drift = New-Object System.Collections.Generic.List[object]
    $values = ConvertTo-Hashtable $State.Values
    foreach ($id in @($values.Keys)) {
        if (-not (Test-AllowedId $id)) { Write-GLog '-' "  Rejected (outside the watched roots): $id"; continue }
        $cur = Get-CurrentRegData $id
        if ($cur -ne $values[$id]) { $drift.Add([pscustomobject]@{ Kind = 'Registry'; Id = $id; Baseline = $values[$id]; Current = $cur; PackageName = '' }) }
    }
    foreach ($t in @($State.Tasks)) {
        $st = Get-TaskByPath $t
        if ($st -and [string]$st.State -ne 'Disabled') { $drift.Add([pscustomobject]@{ Kind = 'Task'; Id = $t; Baseline = 'Disabled'; Current = [string]$st.State; PackageName = '' }) }
    }
    $deprov = @($State.Deprovisioned)
    if ($deprov.Count) {
        foreach ($p in (Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue)) {
            $key = "$($p.DisplayName)_$($p.PublisherId)"
            if ($deprov -contains $key) { $drift.Add([pscustomobject]@{ Kind = 'App'; Id = $key; Baseline = 'Deprovisioned'; Current = 'Provisioned'; PackageName = [string]$p.PackageName }) }
        }
    }
    return $drift.ToArray()
}

function Restore-Drift($Drift, $State) {
    $restored = 0; $failed = 0
    $values = ConvertTo-Hashtable $State.Values
    foreach ($d in $Drift) {
        switch ($d.Kind) {
            'Registry' {
                if (Set-RegData $d.Id $values[$d.Id]) { $restored++; Write-GLog '+' "  HKLM\$($d.Id.Replace('|', ' : ')) = $($d.Baseline)  (was $($d.Current))" }
                else { $failed++ }
            }
            'Task' {
                $st = Get-TaskByPath $d.Id
                try { $st | Disable-ScheduledTask -ErrorAction Stop | Out-Null; $restored++; Write-GLog '+' "  Task disabled again: $($d.Id)" }
                catch { $failed++; Write-GLog '-' "  Task $($d.Id) : $($_.Exception.Message)" }
            }
            'App' {
                try { Remove-AppxProvisionedPackage -Online -PackageName $d.PackageName -ErrorAction Stop | Out-Null; $restored++; Write-GLog '+' "  App deprovisioned again: $($d.Id)" }
                catch { $failed++; Write-GLog '-' "  App $($d.Id) : $($_.Exception.Message)" }
            }
        }
    }
    return @{ Restored = $restored; Failed = $failed }
}

# pending.json: what an update changed and waits for the user's choice (read by LexBoosT Tweaks & Tools).
function Save-Pending($Drift, [string]$FromBuild, [string]$ToBuild) {
    $items = @($Drift | ForEach-Object { @{ Kind = $_.Kind; Id = $_.Id; Baseline = $_.Baseline; Current = $_.Current } })
    Save-Json @{ DetectedAt = (Get-Date).ToString('o'); FromBuild = $FromBuild; ToBuild = $ToBuild; Items = $items } $PendingPath
}

function Clear-Pending { Remove-Item -LiteralPath $PendingPath -Force -ErrorAction SilentlyContinue }

# result.json: outcome of the last Apply / Dismiss, shown by LexBoosT Tweaks & Tools.
function Save-Result([string]$Action, [int]$Restored, [int]$Failed) {
    Save-Json @{ Action = $Action; At = (Get-Date).ToString('o'); Restored = $Restored; Failed = $Failed } (Join-Path $GuardianDir 'result.json')
}

# ---------------------------------------------------------------- modes
switch ($Mode) {
    'PreInstall' {
        if (Test-Path -LiteralPath $StatePath) {
            # Playbook re-run: the system is already tweaked, keep the first pre-install snapshot.
            Write-GLog '+' 'Guardian already installed: existing managed items will be merged at Install'
        }
        Save-Json (Get-Snapshot) $PrePath
        Write-GLog '+' "Pre-install snapshot saved ($PrePath)"
    }

    'Install' {
        $post = Get-Snapshot
        $pre = Read-Json $PrePath
        $old = Read-Json $StatePath
        $preValues = if ($pre) { ConvertTo-Hashtable $pre.Values } else { @{} }
        $preTasks  = if ($pre) { ConvertTo-Hashtable $pre.Tasks } else { @{} }
        $preDeprov = if ($pre) { @($pre.Deprovisioned) } else { @() }
        if (-not $pre) { Write-GLog '-' 'No pre-install snapshot: only previously managed items are kept' }

        # Managed values: baseline = value at the end of the playbook ("Absent" = deleted by it).
        $values = if ($old) { ConvertTo-Hashtable $old.Values } else { @{} }
        foreach ($id in $post.Values.Keys) {
            if ($pre -and $preValues[$id] -ne $post.Values[$id]) { $values[$id] = $post.Values[$id] }
            elseif ($values.ContainsKey($id)) { $values[$id] = $post.Values[$id] }
        }
        foreach ($id in $preValues.Keys) { if (-not $post.Values.ContainsKey($id)) { $values[$id] = 'Absent' } }

        # Values declared by the playbook: managed when the current value is a declared one.
        $manifestPath = Join-Path $PSScriptRoot $ManifestName
        $man = Read-Manifest $manifestPath
        $manifest = if ($man) { @($man.Values) } else { @() }
        $fromManifest = 0
        foreach ($m in $manifest) {
            $id = [string]$m.Id
            if (-not $id -or $id.IndexOf('|') -lt 1) { continue }
            $cur = Get-CurrentRegData $id
            if (@($m.Data) -contains $cur) {
                if (-not $values.ContainsKey($id)) { $fromManifest++ }
                $values[$id] = $cur
            }
        }
        if ($manifest.Count) { Write-GLog '+' "Manifest: $($manifest.Count) declared value(s), $fromManifest added (current value = declared value)" }
        else { Write-GLog '-' "No manifest ($manifestPath): declared values not added" }

        $tasks = @(if ($old) { @($old.Tasks) })
        foreach ($t in $post.Tasks.Keys) {
            if ($post.Tasks[$t] -eq 'Disabled' -and $preTasks.ContainsKey($t) -and $preTasks[$t] -ne 'Disabled' -and $tasks -notcontains $t) { $tasks += $t }
        }
        # Tasks declared by the playbook: managed when they are disabled now ('Disabled'), or
        # absent now for the ones it deletes ('Absent': disabled again if an update re-creates them).
        $taskAdded = 0
        foreach ($mt in @(if ($man) { $man.Tasks })) {
            $p = [string]$mt.Path
            if (-not $p.StartsWith('\') -or $tasks -contains $p) { continue }
            $st = Get-TaskByPath $p
            if (($mt.Want -eq 'Disabled' -and $st -and [string]$st.State -eq 'Disabled') -or ($mt.Want -eq 'Absent' -and -not $st)) {
                $tasks += $p; $taskAdded++
            }
        }
        if ($man) { Write-GLog '+' "Manifest: $(@($man.Tasks).Count) declared task(s), $taskAdded added (disabled or deleted now)" }

        $deprov = @(if ($old) { @($old.Deprovisioned) })
        foreach ($f in $post.Deprovisioned) { if ($preDeprov -notcontains $f -and $deprov -notcontains $f) { $deprov += $f } }

        Save-Json @{ LastBuild = $post.Build; Values = $values; Tasks = $tasks; Deprovisioned = $deprov } $StatePath
        Write-GLog '+' "Managed: $($values.Count) registry value(s), $($tasks.Count) task(s), $($deprov.Count) deprovisioned app(s) - build $($post.Build)"

        # Copy the script where the task runs it from, then register the task.
        try {
            New-Item -Path $InstallDir -ItemType Directory -Force | Out-Null
            if ($PSCommandPath -ne (Join-Path $InstallDir 'LexBoosTGuardian.ps1')) {
                Copy-Item -LiteralPath $PSCommandPath -Destination $InstallDir -Force
                if (Test-Path -LiteralPath $manifestPath) { Copy-Item -LiteralPath $manifestPath -Destination $InstallDir -Force }
            }
            Register-GuardianTask
            Write-GLog '+' "Task $TaskPath$TaskName registered (SYSTEM, at startup + Windows Update install start)"
        } catch { Write-GLog '-' "Task registration failed: $($_.Exception.Message)" }
    }

    'Uninstall' {
        Unregister-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
        Write-GLog '+' "Task $TaskPath$TaskName removed (state kept in $GuardianDir)"
    }

    'Run' {
        $state = Read-Json $StatePath
        if (-not $state) { Write-GLog '-' 'No state: run -Mode Install first'; break }
        $values = ConvertTo-Hashtable $state.Values
        $tasks = @($state.Tasks)
        $build = Get-BuildId

        if ($build -eq $state.LastBuild) {
            # An update is installed but waits for a restart: what differs now may come from it,
            # so the baseline is NOT refreshed (it was refreshed when the installation started).
            if (Test-RebootPending) { Write-GLog '+' "Build $build, restart pending after an update: baseline kept"; break }
            # Changes found after an update wait for the user's choice (Ask mode): keep the baseline.
            if (Test-Path -LiteralPath $PendingPath) { Write-GLog '+' "Build ${build}: changes waiting for the user's choice, baseline kept"; break }
            # Same build: whatever differs now was changed on purpose (user, INSTALLSOFTS): keep it.
            $changed = 0
            foreach ($id in @($values.Keys)) {
                $cur = Get-CurrentRegData $id
                if ($cur -ne $values[$id]) { $values[$id] = $cur; $changed++ }
            }
            $kept = @()
            foreach ($t in $tasks) {
                $st = Get-TaskByPath $t
                if (-not $st -or [string]$st.State -eq 'Disabled') { $kept += $t } else { $changed++ }   # re-enabled by the user
            }
            Save-Json @{ LastBuild = $build; Values = $values; Tasks = $kept; Deprovisioned = @($state.Deprovisioned) } $StatePath
            if ($changed) { Write-GLog '+' "Build $build unchanged: baseline refreshed ($changed setting(s) changed since last check)" }
            break
        }

        $deprov = @($state.Deprovisioned)
        if ((Get-GuardianMode) -eq 'Ask') {
            Write-GLog '+' "Windows build changed: $($state.LastBuild) -> $build. Looking for settings reverted by the update (Ask mode: nothing is restored yet)..."
            $drift = @(Get-Drift $state)
            if ($drift.Count) {
                Save-Pending $drift ([string]$state.LastBuild) $build
                Write-GLog '+' "$($drift.Count) setting(s) reverted by the update: waiting for the user's choice (pending.json)"
            } else { Clear-Pending; Write-GLog '+' 'Nothing reverted by the update.' }
            # The new build becomes the reference build; the baseline values stay as they are.
            Save-Json @{ LastBuild = $build; Values = $values; Tasks = $tasks; Deprovisioned = $deprov } $StatePath
            break
        }

        Write-GLog '+' "Windows build changed: $($state.LastBuild) -> $build. Restoring settings reverted by the update..."
        $drift = @(Get-Drift $state)
        $r = Restore-Drift $drift $state
        Clear-Pending
        Save-Json @{ LastBuild = $build; Values = $values; Tasks = $tasks; Deprovisioned = $deprov } $StatePath
        Write-GLog '+' "Done: $($r.Restored) setting(s) restored, $($r.Failed) failure(s). Service start types apply at next restart."
    }

    'Apply' {
        $state = Read-Json $StatePath
        if (-not $state) { Write-GLog '-' 'No state: run -Mode Install first'; break }
        Write-GLog '+' 'Apply requested: restoring the settings reverted by the update...'
        $drift = @(Get-Drift $state)
        $r = Restore-Drift $drift $state
        Clear-Pending
        Save-Json @{ LastBuild = (Get-BuildId); Values = (ConvertTo-Hashtable $state.Values); Tasks = @($state.Tasks); Deprovisioned = @($state.Deprovisioned) } $StatePath
        Save-Result 'Apply' $r.Restored $r.Failed
        Write-GLog '+' "Done: $($r.Restored) setting(s) restored, $($r.Failed) failure(s). Service start types apply at next restart."
    }

    'Dismiss' {
        $state = Read-Json $StatePath
        if (-not $state) { Write-GLog '-' 'No state: run -Mode Install first'; break }
        Write-GLog '+' "Dismiss requested: the changes made by the update become the new baseline."
        $values = ConvertTo-Hashtable $state.Values; $tasks = @($state.Tasks); $deprov = @($state.Deprovisioned)
        $drift = @(Get-Drift $state)
        foreach ($d in $drift) {
            switch ($d.Kind) {
                'Registry' { $values[$d.Id] = $d.Current }
                'Task'     { $tasks = @($tasks | Where-Object { $_ -ne $d.Id }) }
                'App'      { $deprov = @($deprov | Where-Object { $_ -ne $d.Id }) }
            }
        }
        Clear-Pending
        Save-Json @{ LastBuild = (Get-BuildId); Values = $values; Tasks = $tasks; Deprovisioned = $deprov } $StatePath
        Save-Result 'Dismiss' $drift.Count 0
        Write-GLog '+' "Done: $($drift.Count) change(s) accepted."
    }
}

# Keep the 20 most recent logs.
Get-ChildItem -LiteralPath $LogDir -Filter 'Guardian-*.log' -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending | Select-Object -Skip 20 | Remove-Item -Force -ErrorAction SilentlyContinue

$global:LASTEXITCODE = 0
exit 0
