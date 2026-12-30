#Requires -Version 5.1

[CmdletBinding()]
param()

$ErrorActionPreference = 'Continue'

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'Restarting as Administrator...'
    Start-Process -FilePath PowerShell -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -Verb RunAs
    exit 0
}

function Write-Log { param([string]$Status, [string]$Message); Write-Host "[$Status] $Message" }

Write-Host '============================================'
Write-Host '       OPTIMISATIONS Registry Tweaks'
Write-Host '============================================'

# Tweaks shared between the InstallSofts toggles and the LexBoosT OS playbook.
# Extracted from EXPLORER.PS1 and SEARCH.PS1 so they live in a single place.

$regValues = @(
    # --- Animations / Visual (AnimationsToggleService) ---
    @{ Path = 'Registry::HKCU\Control Panel\Desktop'; Name = 'DragFullWindows'; Value = '1'; Type = 'REG_SZ' }
    @{ Path = 'Registry::HKCU\Control Panel\Desktop'; Name = 'FontSmoothing'; Value = '2'; Type = 'REG_SZ' }
    @{ Path = 'Registry::HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'IconsOnly'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'ListviewAlphaSelect'; Value = '1'; Type = 'REG_DWORD' }

    # --- Hidden files (HiddenFilesToggleService) ---
    @{ Path = 'Registry::HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'Hidden'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKU\.DEFAULT\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'Hidden'; Value = '1'; Type = 'REG_DWORD' }

    # --- File extensions (FileExtensionsToggleService) ---
    @{ Path = 'Registry::HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'HideFileExt'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKU\.DEFAULT\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'HideFileExt'; Value = '0'; Type = 'REG_DWORD' }

    # --- Taskbar: combine buttons (CombineTaskbarButtonsToggleService) ---
    @{ Path = 'Registry::HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'TaskbarGlomLevel'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'MMTaskbarGlomLevel'; Value = '0'; Type = 'REG_DWORD' }

    # --- Activity history (ActivityHistoryToggleService) ---
    @{ Path = 'Registry::HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'Start_TrackDocs'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'Start_TrackProgs'; Value = '0'; Type = 'REG_DWORD' }

    # --- End-task right-click (EndTaskRightClickToggleService) ---
    @{ Path = 'Registry::HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced\TaskbarDeveloperSettings'; Name = 'TaskbarEndTask'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKU\.DEFAULT\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced\TaskbarDeveloperSettings'; Name = 'TaskbarEndTask'; Value = '1'; Type = 'REG_DWORD' }

    # --- Driver updates (DriverUpdatesToggleService) ---
    @{ Path = 'Registry::HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Device Metadata'; Name = 'PreventDeviceMetadataFromNetwork'; Value = '1'; Type = 'REG_DWORD' }

    # --- Telemetry (TelemetryToggleService) ---
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\Diagtrack-Listener'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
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
    try {
        if (-not (Test-Path $entry.Path)) { New-Item -Path $entry.Path -Force -ErrorAction Stop | Out-Null }
        $propType = switch ($entry.Type) { 'REG_SZ' { 'String' } 'REG_EXPAND_SZ' { 'ExpandString' } 'REG_DWORD' { 'DWord' } 'REG_BINARY' { 'Binary' } 'REG_NONE' { 'None' } default { 'String' } }
        New-ItemProperty -Path $entry.Path -Name $entry.Name -Value $entry.Value -PropertyType $propType -Force -ErrorAction Stop | Out-Null
        $set++
    } catch { Write-Log '-' "Failed: $_" }
}

Write-Log '+' "$set registry values set"

if ($userHivesModule) { Dismount-UserHives }
Write-Host '============================================'
Write-Host '       Done!'
Write-Host '============================================'

exit 0
