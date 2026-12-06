#Requires -Version 5.1

[CmdletBinding()]
param()

$ErrorActionPreference = 'Continue'

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'Restarting as Administrator...'
    Start-Process -FilePath PowerShell -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -Verb RunAs
    exit 0
}

# Ensure the HKU PSDrive exists (not always present in restricted PS sessions)
if (-not (Get-PSDrive -Name HKU -ErrorAction SilentlyContinue)) {
    New-PSDrive -Name HKU -PSProvider Registry -Root HKEY_USERS -Description "HKEY Users" | Out-Null
}

function Write-Log {
    param([string]$Status, [string]$Message)
    Write-Host "[$Status] $Message"
}

Write-Host '============================================'
Write-Host '       SEARCH Registry Tweaks'
Write-Host '============================================'

$regValues = @(
    @{ Path = 'Registry::HKCU\Software\Microsoft\Windows\CurrentVersion\Search'; Name = 'SearchboxTaskbarMode'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\Software\Microsoft\Windows\CurrentVersion\Search'; Name = 'SearchboxTaskbarModeCache'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\Software\Microsoft\Windows\CurrentVersion\Search'; Name = 'BingSearchEnabled'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\Software\Microsoft\Windows\CurrentVersion\Search'; Name = 'HistoryViewEnabled'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\Software\Microsoft\Windows\CurrentVersion\Search'; Name = 'HasAboveLockTips'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\Software\Microsoft\Windows\CurrentVersion\Search'; Name = 'AllowSearchToUseLocation'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\Software\Microsoft\Windows\CurrentVersion\SearchSettings'; Name = 'SafeSearchMode'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'ShowTaskViewButton'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKU\.DEFAULT\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'ShowTaskViewButton'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'LastActiveClick'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKU\.DEFAULT\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'LastActiveClick'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Policies\Microsoft\Windows\Windows Chat'; Name = 'ChatIcon'; Value = '3'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'TaskbarMn'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKU\.DEFAULT\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'TaskbarMn'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'TaskbarBadges'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'TaskbarFlashing'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'MMTaskbarEnabled'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'MMTaskbarMode'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'TaskbarSn'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'TaskbarSd'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\SOFTWARE\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\TrayNotify'; Name = 'SystemTrayChevronVisibility'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\Software\Microsoft\TabletTip\1.7'; Name = 'TipbandDesiredVisibility'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'TaskbarCompanion'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'CopilotPWAPin'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'RecallPin'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name = 'AllowCommercialDataPipeline'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name = 'AllowDeviceNameInTelemetry'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name = 'DisableEnterpriseAuthProxy'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name = 'MicrosoftEdgeDataOptIn'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name = 'DisableTelemetryOptInChangeNotification'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name = 'DisableTelemetryOptInSettingsUx'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name = 'LimitEnhancedDiagnosticDataWindowsAnalytics'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name = 'LimitDiagnosticLogCollection'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name = 'LimitDumpCollection'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Microsoft\PolicyManager\current\device\System'; Name = 'AllowExperimentation'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\SQMLogger'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\SetupPlatformTel'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\Circular Kernel Context Logger'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\DiagLog'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\LwtNetLog'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\Microsoft-Windows-Rdp-Graphics-RdpIdd-Trace'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\NtfsLog'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\ReFSLog'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\UBPM'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\WiFiSession'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\Cellcore'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\CimFSUnionFS-Filter'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\FaceTel'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\FilterMgr-Logger'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\HolographicDevice'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\Mellanox-Kernel'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\Microsoft-Windows-AssignedAccess-Trace'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\Microsoft-Windows-Setup'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\NBSMLOGGER'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\PEAuthLog'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\RdrLog'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\ReadyBoot'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\SetupPlatform'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\SpoolerLogger'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\TCPIPLOGGER'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\TileStore'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\Tpm'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\WdiContextLog'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\WFP-IPsec Trace'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\WiFiDriverHVSession'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\WiFiDriverHVSessionRepro'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\WiFiDriverIHVSession'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\WiFiDriverIHVSessionRepro'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\WMI_Traces'; Name = 'Start'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\PerfTrack'; Name = 'Disabled'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Policies\Microsoft\Windows\AppCompat'; Name = 'AITEnable'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Diagnostics\DiagTrack'; Name = 'ShowedToastAtLevel'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\CPSS\Store\ImproveInkingAndTyping'; Name = 'Value'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\SearchSettings'; Name = 'IsDeviceSearchHistoryEnabled'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\SearchSettings'; Name = 'IsDynamicSearchBoxEnabled'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\SearchSettings'; Name = 'IsMSACloudSearchEnabled'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\SearchSettings'; Name = 'IsAADCloudSearchEnabled'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\SOFTWARE\Microsoft\Narrator\NoRoam'; Name = 'OnlineServicesEnabled'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\SOFTWARE\Microsoft\Narrator\NoRoam'; Name = 'ScriptingEnabled'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\CPSS\Store\InkingAndTypingPersonalization'; Name = 'Value'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name = 'AllowDesktopAnalyticsProcessing'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name = 'AllowWUfBCloudProcessing'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name = 'AllowUpdateComplianceProcessing'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\DataCollection'; Name = 'MaxTelemetryAllowed'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Policies\Microsoft\Windows\System'; Name = 'EnableFontProviders'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Policies\Microsoft\Windows\HandwritingErrorReporting'; Name = 'PreventHandwritingErrorReports'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Microsoft\WcmSvc\wifiservice'; Name = 'WifiSense'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Policies\Microsoft\Windows\NetworkConnectivityStatusIndicator'; Name = 'DisablePassivePolling'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Policies\Microsoft\Windows\Photos'; Name = 'DisableCameraUpload'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupProfile'; Name = 'EnableStartupTelemetry'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Policies\Microsoft\WindowsStore'; Name = 'DisableStoreTelemetry'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Policies\Microsoft\Windows\WinSAT'; Name = 'DisableWinSAT'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\FeatureManagement\Overrides\8\1694661260'; Name = 'Variant'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\FeatureManagement\Overrides\8\1694661260'; Name = 'VariantPayload'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\FeatureManagement\Overrides\8\1694661260'; Name = 'VariantPayloadKind'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\FeatureManagement\Overrides\8\1694661260'; Name = 'EnabledState'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SYSTEM\CurrentControlSet\Control\FeatureManagement\Overrides\8\1694661260'; Name = 'EnabledStateOptions'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Policies\Microsoft\Windows\System'; Name = 'EnableSharedPCMode'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Policies\Microsoft\Windows NT\Printers\PointAndPrint'; Name = 'RestrictDriverInstallationToAdministrators'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Policies\Microsoft\Internet Explorer\SQM'; Name = 'DisableCustomerImprovementProgram'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\SOFTWARE\Policies\Microsoft\Internet Explorer\SQM'; Name = 'DisableCustomerImprovementProgram'; Value = '1'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKLM\SOFTWARE\Policies\Microsoft\Windows\Windows Search'; Name = 'AllowCortana'; Value = '0'; Type = 'REG_DWORD' }
    @{ Path = 'Registry::HKCU\SOFTWARE\Policies\Microsoft\Windows\Windows Search'; Name = 'AllowCortana'; Value = '0'; Type = 'REG_DWORD' }
)

# SID of the account whose hive is being written: AME runs this script in the
# user session (elevated), so HKCU == HKU\<current user SID>. Reading values
# back through HKU\<SID> is independent of this process's HKCU context — the
# same check a standalone elevated probe used successfully on build 26300.10075.
$script:CurrentUserSid = ([Security.Principal.WindowsIdentity]::GetCurrent().User).Value

function To-ProviderPath {
    <# Convert a "Registry::HKLM\..." / "Registry::HKCU\..." path to the
       PowerShell registry-provider form "HKLM:\..." / "HKCU:\...".
       The "Registry::" prefix used in the value table is not a valid provider
       path (Test-Path / New-Item / New-ItemProperty reject it), which is why
       the original code always fell through to reg.exe. #>
    param([string]$Path)
    $p = $Path -replace '^Registry::', ''
    return ($p -replace '^(HKLM|HKCU|HKU|HKCR|HKCC)\\', '$1:\')
}

function Test-RegValueWritten {
    <# Read the value back through the .NET RegistryKey API and compare both the
       stored kind (GetValueKind) and the data. PSObject.Properties[] does NOT
       expose registry values, so the previous check failed on every valid write.
       HKCU values are read from HKEY_USERS\<SID>: independent of this process's
       HKCU mapping. HKCU is only used when the SID is unknown. #>
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)]$Value,
        [Parameter(Mandatory = $true)][string]$Type
    )
    $p = $Path -replace '^Registry::', ''
    if ($p -match '^HKCU\\(.*)$') {
        $checkPath = if ($script:CurrentUserSid) { "Registry::HKEY_USERS\$($script:CurrentUserSid)\$($Matches[1])" }
                     else { "Registry::HKEY_CURRENT_USER\$($Matches[1])" }
    }
    elseif ($p -match '^HKLM\\(.*)$') { $checkPath = "Registry::HKEY_LOCAL_MACHINE\$($Matches[1])" }
    else { $checkPath = "Registry::$p" }

    $expectedKind = switch ($Type) {
        'REG_DWORD'     { [Microsoft.Win32.RegistryValueKind]::DWord }
        'REG_SZ'        { [Microsoft.Win32.RegistryValueKind]::String }
        'REG_EXPAND_SZ' { [Microsoft.Win32.RegistryValueKind]::ExpandString }
        'REG_BINARY'    { [Microsoft.Win32.RegistryValueKind]::Binary }
        'REG_NONE'      { [Microsoft.Win32.RegistryValueKind]::None }
        default         { [Microsoft.Win32.RegistryValueKind]::String }
    }
    try {
        $key = Get-Item -LiteralPath $checkPath -ErrorAction Stop
        if ($key.GetValueNames() -notcontains $Name) {
            Write-Log '-' "  verify FAILED: '$Name' absent in $checkPath"
            return $false
        }
        $kind = $key.GetValueKind($Name)
        if ($kind -ne $expectedKind) {
            Write-Log '-' "  verify FAILED: $checkPath\$Name kind=$kind (expected $expectedKind)"
            return $false
        }
        $actual = $key.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        $ok = if ($kind -eq [Microsoft.Win32.RegistryValueKind]::DWord) { [uint32]$actual -eq [uint32]$Value }
              else { [string]$actual -eq [string]$Value }
        if (-not $ok) { Write-Log '-' "  verify FAILED: $checkPath\$Name = $actual (expected $Value)" }
        return $ok
    }
    catch {
        Write-Log '-' "  verify: cannot read $checkPath\$Name : $($_.Exception.Message)"
        return $false
    }
}

function Write-RegValue {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [Parameter(Mandatory = $true)]
        [string]$Name,
        [Parameter(Mandatory = $true)]
        $Value,
        [Parameter(Mandatory = $true)]
        [string]$Type
    )

    # Attempt 1: native PowerShell registry provider.
    # Provider cmdlets need "HKCU:\..." — the "Registry::" prefix used in the
    # value table is not a valid provider path (Test-Path/New-Item reject it),
    # which is why the original code always fell through to reg.exe.
    $provPath = To-ProviderPath -Path $Path
    $providerOk = $false
    try {
        if (-not (Test-Path $provPath)) {
            New-Item -Path $provPath -Force -ErrorAction Stop | Out-Null
        }
        $propType = switch ($Type) {
            'REG_SZ'        { 'String' }
            'REG_EXPAND_SZ' { 'ExpandString' }
            'REG_DWORD'     { 'DWord' }
            'REG_BINARY'    { 'Binary' }
            'REG_NONE'      { 'None' }
            default         { 'String' }
        }
        New-ItemProperty -Path $provPath -Name $Name -Value $Value -PropertyType $propType -Force -ErrorAction Stop | Out-Null
        $providerOk = $true
    }
    catch { }

    # A provider write is only trusted once the value has been read back.
    if ($providerOk -and (Test-RegValueWritten -Path $Path -Name $Name -Value $Value -Type $Type)) {
        return $true
    }

    # Attempt 2: reg.exe opens the key with minimal access (KEY_SET_VALUE) and
    # succeeds on ACL-restricted keys such as ...\Search / ...\SearchSettings
    # where the PowerShell registry provider is denied broader access. It is
    # also used when the provider write "succeeded" but the value never landed.
    # Log the target SID, registry path, exit code and the error text, then
    # verify the value before reporting success.
    $regPath = $Path -replace '^Registry::', ''
    $errText = (& cmd.exe /c "reg add `"$regPath`" /v `"$Name`" /t $Type /d `"$Value`" /f 2>&1" | Out-String).Trim()
    $exitCode = $LASTEXITCODE
    Write-Log '-' "reg add: SID=$script:CurrentUserSid path=$regPath value=$Name exit=$exitCode error='$errText'"
    if ($exitCode -eq 0 -and (Test-RegValueWritten -Path $Path -Name $Name -Value $Value -Type $Type)) {
        return $true
    }
    return $false
}

$total = $regValues.Count
$set = 0
foreach ($entry in $regValues) {
    if (Write-RegValue -Path $entry.Path -Name $entry.Name -Value $entry.Value -Type $entry.Type) {
        $set++
    } else {
        Write-Log '-' "Failed to set $($entry.Path)\$($entry.Name) (write failed or read-back verification failed)"
    }
}

# --- Protected autologger keys: require TrustedInstaller ---
$protectedAutologgers = @(
    @{ Path = 'HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\NetCore'; Value = 0 }
    @{ Path = 'HKLM\SYSTEM\CurrentControlSet\Control\WMI\Autologger\RadioMgr'; Value = 0 }
)
$total += $protectedAutologgers.Count

$minSudo = Join-Path $env:SystemRoot 'LexBoosTOS\Utilities\MinSudo.exe'
foreach ($auto in $protectedAutologgers) {
    $key = $auto.Path
    $val = $auto.Value
    try {
        $regCmd = "reg add `"$key`" /v Start /t REG_DWORD /d $val /f"
        if (Test-Path $minSudo) {
            $proc = Start-Process -FilePath $minSudo -ArgumentList "--NoLogo --TrustedInstaller --Privileged cmd.exe /c `"$regCmd`"" -Wait -PassThru -WindowStyle Hidden
            if ($proc.ExitCode -eq 0) {
                # Verify the value landed before counting it (TrustedInstaller writes are not read-back checked elsewhere).
                $actual = (Get-ItemProperty -Path "Registry::$key" -ErrorAction SilentlyContinue).Start
                if ($actual -eq $val) { $set++; Write-Log '+' "Set protected key: $key (verified=$actual)"; continue }
                Write-Log '-' "Protected key $key : exit 0 but read-back mismatch (actual=$actual, expected=$val)"
                continue
            }
        }
        # fallback: direct attempt
        Invoke-Expression $regCmd | Out-Null
        if ($LASTEXITCODE -eq 0) {
            $actual = (Get-ItemProperty -Path "Registry::$key" -ErrorAction SilentlyContinue).Start
            if ($actual -eq $val) { $set++; Write-Log '+' "Set protected key: $key (verified=$actual)" }
            else { Write-Log '-' "Protected key $key : exit 0 but read-back mismatch (actual=$actual, expected=$val)"; throw "verify failed" }
        } else { throw "reg exit $LASTEXITCODE" }
    } catch {
        Write-Log '-' "Failed to set protected key ${key}: $_"
    }
}

Write-Log '+' "$set/$total registry values verified"
Write-Host '============================================'
Write-Host '       Done!'
Write-Host '============================================'

# Non-zero when any value could not be verified, so AME does not report a false success.
if ($set -lt $total) {
    Write-Log '-' "$($total - $set) value(s) could not be verified"
    exit 1
}
exit 0
