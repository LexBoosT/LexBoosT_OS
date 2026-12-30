#Requires -RunAsAdministrator

function Write-Log {
    param([string]$Status, [string]$Message)
    Write-Host "[$Status] $Message"
}

$caps = @(
    'activity','appDiagnostics','appointments','backgroundSpatialPerception',
    'calendar','callHistory','cellularData','chat','contacts','email','eyeTracker',
    'gazeInput','generativeAI','humanPresence','location','motion',
    # 'passkeys' NOT denied: it blocks third-party passkey managers / apps using passkeys.
    'notifications','phoneCall','phoneCallHistory','spatialPerception',
    'tasks','userAccountInformation','userDataTasks','userNotificationListener',
    'voiceActivation','wifiData','wifiDirect'
)

$scopes = @('HKLM:\SOFTWARE','Registry::HKEY_USERS\.DEFAULT\Software')
foreach ($scope in $scopes) {
    foreach ($cap in $caps) {
        $base = $scope + '\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\' + $cap
        try { New-Item -Path $base -Force -ErrorAction SilentlyContinue | Out-Null } catch {}
        try { Set-ItemProperty -Path $base -Name 'Value' -Value 'Deny' -Type String -Force -ErrorAction SilentlyContinue } catch {}
        $np = $base + '\NonPackaged'
        try { New-Item -Path $np -Force -ErrorAction SilentlyContinue | Out-Null } catch {}
        try { Set-ItemProperty -Path $np -Name 'Value' -Value 'Deny' -Type String -Force -ErrorAction SilentlyContinue } catch {}
    }
}

# Upgrade path: older versions denied 'passkeys' - give it back to Windows (default Allow).
foreach ($scope in $scopes) {
    $pk = $scope + '\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\passkeys'
    foreach ($p in $pk, ($pk + '\NonPackaged')) {
        if ((Get-ItemProperty -Path $p -Name 'Value' -ErrorAction SilentlyContinue).Value -eq 'Deny') {
            Remove-ItemProperty -Path $p -Name 'Value' -ErrorAction SilentlyContinue
        }
    }
}

# No per-user writes needed: HKLM\...\ConsentStore\<cap> Value=Deny is the DEVICE-wide switch
# (Settings > Privacy > "<capability> access" off) and applies to every account, existing
# or created later. HKU\.DEFAULT is NOT the template of new accounts (it is the LocalSystem
# profile used by the logon screen): it is written only so the logon screen gets the same
# deny. Each user's own toggle (HKCU) is left at the Windows default.

$global:LASTEXITCODE = 0
Write-Log '+' "ConsentStore Deny applied to $($caps.Count) capabilities (device-wide HKLM switch, all accounts; .DEFAULT = logon screen)."
exit 0
