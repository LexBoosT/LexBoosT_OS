# ============================================================================
# PHONELINK.PS1  (option "Keep Phone Link" in playbook.conf)
#
# Phone Link + Cross Device are kept by APPX-REMOVER / CROSSDEVICERESUME when the
# option is checked. This script undoes the playbook settings that block them:
#   - removes the "Deprovisioned" flags (an older install may have removed them)
#   - reinstalls Phone Link from the Microsoft Store if it is missing (upgrade case)
#   - re-allows the capabilities Phone Link needs (calls, messages, contacts)
#   - removes the background priority lowering of PhoneExperienceHost
#   - removes the Cross Device Resume kill task
# Runs elevated as the current user (runas: currentUserElevated). No user interaction.
# ============================================================================
$ErrorActionPreference = 'SilentlyContinue'

function Write-Log {
    param([string]$Status, [string]$Message)
    Write-Host "[$Status] $Message"
}

Write-Log '+' 'Keep Phone Link: enabling Phone Link / Cross Device...'

# 1. Allow the packages to be provisioned again
$store = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Appx\AppxAllUserStore\Deprovisioned'
foreach ($family in 'Microsoft.YourPhone_8wekyb3d8bbwe', 'MicrosoftWindows.CrossDevice_cw5n1h2txyewy') {
    if (Test-Path "$store\$family") {
        Remove-Item -Path "$store\$family" -Recurse -Force
        Write-Log '+' "Deprovisioned flag removed: $family"
    }
}

# 2. Reinstall Phone Link if an older LexBoosT OS version removed it
if (-not (Get-AppxPackage -Name 'Microsoft.YourPhone' -AllUsers)) {
    $winget = Get-Command winget.exe -ErrorAction SilentlyContinue
    if ($winget) {
        Write-Log '+' 'Phone Link missing: installing it from the Microsoft Store...'
        & $winget.Source install --id 9NMPJ99VJBWV --source msstore --accept-package-agreements --accept-source-agreements --silent --disable-interactivity | Out-Null
        if (Get-AppxPackage -Name 'Microsoft.YourPhone') { Write-Log '+' 'Phone Link installed' }
        else { Write-Log '-' 'Phone Link could not be installed (install it from the Microsoft Store)' }
    } else {
        Write-Log '-' 'winget not available: install Phone Link from the Microsoft Store'
    }
} else {
    Write-Log '+' 'Phone Link already installed'
}

# 3. Capabilities used by Phone Link (calls, call history, messages, contacts).
#    DENY-CONSENTSTOREPERMISSIONS.PS1 sets them to Deny machine-wide; back to Allow
#    so Windows asks / lets the user choose in Settings.
$caps = @('phoneCall', 'phoneCallHistory', 'callHistory', 'chat', 'contacts')
foreach ($scope in 'HKLM:\SOFTWARE', 'Registry::HKEY_USERS\.DEFAULT\Software') {
    foreach ($cap in $caps) {
        $base = "$scope\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\$cap"
        if (-not (Test-Path $base)) { New-Item -Path $base -Force | Out-Null }
        Set-ItemProperty -Path $base -Name 'Value' -Value 'Allow' -Type String -Force
    }
}
Write-Log '+' 'Phone Link capabilities allowed (calls, messages, contacts)'

# 4. Normal priority for the Phone Link host
Remove-Item -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\PhoneExperienceHost.exe\PerfOptions' -Recurse -Force

# 5. Cross Device Resume must not be killed at logon
schtasks /Delete /TN 'LexBoosT_CDR_Kill' /F 2>$null | Out-Null

Write-Log '+' 'Phone Link enabled.'
exit 0
