#Requires -Version 5.1
# ============================================================
# UserHives.psm1 - write per-user (HKCU) settings to EVERY user profile
#
# Why: scripts run by AME with "runas: currentUserElevated" only see the hive of the
# account that runs the playbook as HKCU. HKU\.DEFAULT is NOT the template of new
# accounts (it is the LocalSystem profile used by the logon screen): the template is
# the Default profile hive, %SystemDrive%\Users\Default\NTUSER.DAT.
#
# Targets (each user hive once):
#   - every loaded user NTUSER.DAT hive: logged-on accounts (HKU\S-1-5-21-...) and the
#     hives AME loads for the other accounts while a playbook runs (HKU\AME_UserHive_*);
#   - the Default profile hive (accounts created later). It is mounted here as
#     HKU\LexBoosT_DefaultUser when nobody has loaded it, and unmounted by
#     Dismount-UserHives.
# Service profiles (S-1-5-18/19/20) are never targeted.
#
# Used by the playbook scripts (Executables\Scripts) and by the post-update guard
# (%SystemRoot%\LexBoosTOS\Scripts\Guardian).
# ============================================================

$script:MountName = 'LexBoosT_DefaultUser'
$script:MountedByUs = $false

function Get-DefaultProfileHivePath {
    $def = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList' -Name 'Default' -ErrorAction SilentlyContinue).Default
    if (-not $def) { $def = Join-Path $env:SystemDrive 'Users\Default' }
    return (Join-Path ([Environment]::ExpandEnvironmentVariables($def)) 'NTUSER.DAT')
}

function Get-UserHiveNames {
    <#
      .SYNOPSIS  Names (under HKEY_USERS) of all user profile hives, Default included.
      .PARAMETER NoMount  Do not mount the Default hive when it is not loaded.
    #>
    [CmdletBinding()]
    param([switch]$NoMount)

    $names = New-Object System.Collections.Generic.List[string]
    $defaultLoaded = $false
    $defaultTail = '\Users\Default\NTUSER.DAT'
    $hiveList = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\hivelist' -ErrorAction SilentlyContinue
    if ($hiveList) {
        foreach ($p in $hiveList.PSObject.Properties) {
            if ($p.Name -notlike '\REGISTRY\USER\*') { continue }
            $file = ([string]$p.Value).Trim([char]0, ' ')        # hivelist data ends with a NUL
            if ($file -notmatch '\\NTUSER\.DAT$') { continue }                 # skips UsrClass.dat (_Classes)
            if ($file -match '\\ServiceProfiles\\|\\config\\systemprofile\\') { continue }
            $name = $p.Name.Substring('\REGISTRY\USER\'.Length)
            if ($name -in 'S-1-5-18', 'S-1-5-19', 'S-1-5-20', '.DEFAULT') { continue }
            if ($file.EndsWith($defaultTail, [StringComparison]::OrdinalIgnoreCase)) { $defaultLoaded = $true }
            if (-not $names.Contains($name)) { $names.Add($name) }
        }
    }

    if (-not $defaultLoaded -and -not $NoMount) {
        if (Test-Path -LiteralPath "Registry::HKEY_USERS\$script:MountName") {
            $defaultLoaded = $true
            if (-not $names.Contains($script:MountName)) { $names.Add($script:MountName) }
        } else {
            $hive = Get-DefaultProfileHivePath
            if (Test-Path -LiteralPath $hive) {
                $null = & reg.exe load "HKU\$script:MountName" "$hive" 2>&1
                if ($LASTEXITCODE -eq 0) {
                    $script:MountedByUs = $true
                    $names.Add($script:MountName)
                } else {
                    Write-Host "[-] UserHives: could not load the Default profile hive ($hive)"
                }
            }
        }
    }
    # Stream the names (no unary comma): callers enumerate them with foreach / ForEach-Object.
    return $names.ToArray()
}

function Get-CurrentUserHiveName {
    try {
        $sid = ([Security.Principal.WindowsIdentity]::GetCurrent().User).Value
        if ($sid -like 'S-1-5-21-*') { return $sid }
    } catch { }
    return $null
}

function Expand-HkcuEntries {
    <#
      .SYNOPSIS  Turns every "Registry::HKCU\..." / "Registry::HKEY_CURRENT_USER\..." entry of a
                 value table (@{Path; Name; Value; Type}) into one entry per user hive
                 ("Registry::HKU\<hive>\..."). Other entries are returned unchanged.
                 Each entry gets Primary = $true when it targets the account running the
                 script (or is not a per-user entry), $false for the other profiles.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][AllowEmptyCollection()][object[]]$Entries)

    $hives = Get-UserHiveNames
    $me = Get-CurrentUserHiveName
    $out = New-Object System.Collections.Generic.List[object]
    foreach ($e in $Entries) {
        $path = [string]$e.Path
        if ($path -match '^Registry::(HKCU|HKEY_CURRENT_USER)\\(.+)$') {
            $sub = $Matches[2]
            foreach ($h in $hives) {
                $c = @{}
                foreach ($k in $e.Keys) { $c[$k] = $e[$k] }
                $c.Path = "Registry::HKU\$h\$sub"
                $c.Primary = ($h -eq $me)
                $out.Add($c)
            }
            # Process not running as a user account (SYSTEM / TrustedInstaller): HKCU is a
            # service profile, nothing to keep. Running as a user whose hive is not listed
            # (should not happen): keep the original HKCU entry as the primary one.
            if ($me -and ($hives -notcontains $me)) {
                $c = @{}
                foreach ($k in $e.Keys) { $c[$k] = $e[$k] }
                $c.Primary = $true
                $out.Add($c)
            }
        } else {
            $c = @{}
            foreach ($k in $e.Keys) { $c[$k] = $e[$k] }
            $c.Primary = $true
            $out.Add($c)
        }
    }
    return $out.ToArray()   # streamed, like Get-UserHiveNames
}

function Set-UserRegistryValue {
    <#
      .SYNOPSIS  reg.exe-style write of one per-user value to every user hive.
      .EXAMPLE   Set-UserRegistryValue 'Control Panel\Desktop' 'MenuShowDelay' REG_SZ '0'
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true, Position = 0)][string]$SubKey,
        [Parameter(Mandatory = $true, Position = 1)][AllowEmptyString()][string]$Name,
        [Parameter(Mandatory = $true, Position = 2)][ValidateSet('REG_SZ','REG_EXPAND_SZ','REG_DWORD','REG_QWORD','REG_BINARY','REG_MULTI_SZ')][string]$Type,
        [Parameter(Mandatory = $true, Position = 3)][AllowEmptyString()][string]$Data
    )
    $ok = 0
    # Windows PowerShell 5.1 drops empty native arguments: pass "" explicitly.
    $d = if ($Data -eq '') { '""' } else { $Data }
    foreach ($h in (Get-UserHiveNames)) {
        if ($Name -eq '') { $regArgs = @('add', "HKU\$h\$SubKey", '/ve', '/t', $Type, '/d', $d, '/f') }
        else { $regArgs = @('add', "HKU\$h\$SubKey", '/v', $Name, '/t', $Type, '/d', $d, '/f') }
        $null = & reg.exe @regArgs 2>&1
        if ($LASTEXITCODE -eq 0) { $ok++ }
    }
    return $ok
}

function Remove-UserRegistryValue {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true, Position = 0)][string]$SubKey,
        [Parameter(Mandatory = $true, Position = 1)][string]$Name
    )
    foreach ($h in (Get-UserHiveNames)) {
        Remove-ItemProperty -LiteralPath "Registry::HKEY_USERS\$h\$SubKey" -Name $Name -ErrorAction SilentlyContinue
    }
}

function Dismount-UserHives {
    <# Unloads the Default profile hive if this module mounted it. Safe to call anytime. #>
    if (-not $script:MountedByUs) { return }
    [GC]::Collect()
    [GC]::WaitForPendingFinalizers()
    for ($i = 0; $i -lt 10; $i++) {
        $null = & reg.exe unload "HKU\$script:MountName" 2>&1
        if ($LASTEXITCODE -eq 0) { $script:MountedByUs = $false; return }
        Start-Sleep -Milliseconds 300
        [GC]::Collect()
    }
    Write-Host "[-] UserHives: HKU\$script:MountName could not be unloaded (still in use)"
}

Export-ModuleMember -Function Get-UserHiveNames, Get-CurrentUserHiveName, Expand-HkcuEntries, Set-UserRegistryValue, Remove-UserRegistryValue, Dismount-UserHives, Get-DefaultProfileHivePath
