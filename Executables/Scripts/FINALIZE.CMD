@echo off
setlocal enabledelayedexpansion
:: ================================================
:: FINALIZE.CMD - LexBoosT OS final optimizations (one script, run once by final.yml)
::   1. System optimizations      (formerly FINALIZE1.CMD)
::   2. Gaming optimizations      (formerly FINALIZE2.CMD)
::   3. Security and privacy      (formerly FINALIZE3.CMD)
::   4. System cleanup            (formerly FINALIZE4.CMD)
::   5. Event logs, QoS, registry cleanup, Welcome panel (formerly FINALIZE5.CMD)
:: Static registry values are not here: they are !registryValue entries in
:: Configuration\Tasks\final.yml (logged by AME, checked by tools\lint_playbook.py).
:: Scheduled tasks are in SCHEDULED-TASKS-DISABLE.PS1.
:: ================================================

call :CheckAdmin
call :SystemOptimizations
call :GamingOptimizations
call :SecurityPrivacy
call :SystemCleanup
call :EventLogs
call :QoSConfig
call :RegistryCleanup
call :WelcomePanelCleanup
goto :eof

:: ================================================
:: FUNCTIONS
:: ================================================

:CheckAdmin
echo.
echo ================================================
echo ADMINISTRATOR PRIVILEGES VERIFICATION
echo ================================================
echo [+] Checking administrator privileges...
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo [!] net session failed, but the script is already invoked elevated by AME.
    echo [!] Continuing without re-elevation to avoid infinite RunAs loop.
    goto :eof

:: ################################################
:: SYSTEM OPTIMIZATIONS (formerly FINALIZE1.CMD)
:: ################################################

:SystemOptimizations
echo.
echo ================================================
echo SYSTEM OPTIMIZATIONS
echo ================================================

:: (SSD EnergyEstimation IdleState values removed: they only feed the battery
:: energy estimator, they never changed SSD behaviour or latency.)

:: Boot configuration & branding
echo [+] Boot configuration...
bcdedit /set {current} description "LexBoosT OS 27.01" >nul 2>&1
label LexBoosT_OS >nul 2>&1

:: Disable search indexing on non-system drives (reduces I/O micro-stutters during gaming)
echo [+] Disabling search indexing on game drives...
powershell -NoProfile -Command "$sysLetter = $env:SystemDrive.Substring(0,1); Get-Volume | Where-Object { $_.DriveLetter -and $_.DriveLetter -ne $sysLetter -and $_.DriveType -eq 'Fixed' } | ForEach-Object { $drive = \"$($_.DriveLetter):\"; try { $folder = Get-Item $drive -Force; $folder.Attributes = $folder.Attributes -bor [System.IO.FileAttributes]::NotContentIndexed; Write-Host ('[OK] Indexing disabled on ' + $drive) } catch { Write-Warning ('Failed on ' + $drive + ': ' + $_.Exception.Message) } }; Write-Host '[INFO] System drive indexing preserved for Windows Search functionality'" >nul 2>&1

:: Configuring teredo
echo [+] Configuring Teredo...
netsh interface Teredo set state type=default >nul 2>&1
netsh interface Teredo set state servername=default >nul 2>&1

:: Configuring Windows settings
echo [+] Configuring Windows settings...
net accounts /maxpwage:unlimited >nul 2>&1

:: Static registry values moved to Configuration\Tasks\final.yml (logged by AME, checked by tools\lint_playbook.py):
::   - turn off smart card plug and play service
::   - disable notifications network usage

echo [+] Notifications Settings
:: (per-user value(s) moved to Configuration\Tasks\final.yml: !registryValue reaches every user profile, Default included)

:: DMA protection policy removed (Hyper-V DDA compatibility)
echo [+] Skipping DMA enumeration policy (Hyper-V DDA compatibility)

:: Static registry values moved to Configuration\Tasks\final.yml (logged by AME, checked by tools\lint_playbook.py):
::   - disable app-v
::   - disable superfetch's eventlog connection

:: NOTE: DeviceHealthAttestationService (EnableDeviceHealthAttestationService)
:: is intentionally NOT disabled here anymore. Disabling it broke TPM/COD
:: attestation on Playbook-based images (no EK certificates exposed, empty TPM
:: intermediate CA cache, AIK enrollment 404). TPM provisioning/attestation
:: must be preserved, separately from telemetry tweaks.

:: Static registry values moved to Configuration\Tasks\final.yml (logged by AME, checked by tools\lint_playbook.py):
::   - disable font providers
::   - disable wmp media sharing
::   - Disable ESP padding (potentially reduces latency on some UEFI systems).

goto :eof

:: ################################################
:: GAMING OPTIMIZATIONS (formerly FINALIZE2.CMD)
:: ################################################

:GamingOptimizations
echo.
echo ================================================
echo GAMING OPTIMIZATIONS
echo ================================================

:: USB selective suspend - left at Windows defaults (USB stock policy)
echo [+] USB selective suspend left at Windows defaults

:: Disable network card power saving
echo [+] Disabling network card power saving...
PowerShell -WindowStyle Hidden -Command "try { Get-CimInstance -ClassName Win32_NetworkAdapter | Where-Object {($_.NetEnabled -eq $true) -and ($_.Name -like '*Ethernet*' -or $_.Name -like '*Network*')} | ForEach-Object { $path='HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\'+$_.GUID; if (Test-Path $path) { Set-ItemProperty $path PowerSavingMode 0 -Force -ErrorAction SilentlyContinue; Write-Output ('Disabled: '+$_.Name) } else { Write-Warning ('Skipped: '+$path) } } } catch { Write-Warning 'Failed to disable network card power saving' }" >nul 2>&1

:: Static registry values moved to Configuration\Tasks\final.yml (logged by AME, checked by tools\lint_playbook.py):
::   - AFD: send datagrams up to 1500 bytes on the fast path (lower UDP latency).
::     (Not Nagle: Nagle is per-socket / per-interface TcpNoDelay.)

:: MMCSS (Audio / Pro Audio tasks): single source of truth = MMCSS-NIC.PS1 (+ audio.yml).
:: The block that was here overwrote it with inverted categories.

:: (Removed: "Pro Audio format 24bit/48kHz" wrote DWORDs into undocumented MMDevices
::  properties - the device format is a REG_BINARY WAVEFORMATEX, the keys are ACL-protected
::  by AudioEndpointBuilder and Substring(0,10) failed on short device names: no effect.)

:: Disable FTH (Fault Tolerant Heap)
echo [+] Disabling FTH...
REG QUERY "HKLM\SOFTWARE\Microsoft\FTH\State" >nul 2>&1
IF %ERRORLEVEL% EQU 0 (
    REG DELETE "HKLM\SOFTWARE\Microsoft\FTH\State" /f >nul 2>&1
)

:: Static registry values moved to Configuration\Tasks\final.yml (logged by AME, checked by tools\lint_playbook.py):
::   - Memory optimizations

:: Thread priorities: MouClass/KbdClass ThreadPriority=15 are set in Configuration\Tasks\registry\mouse.yml
:: NOTE: 0x0f (15 = HIGH) choisi au lieu de 0x1f (31 = REALTIME) pour la souris/clavier.
:: REALTIME (31) peut provoquer des DPC storms et des freezes systeme sous charge.
:: 15 donne une reactivite maximale sans risque de starvation des threads critiques.

:: Advanced gaming optimizations
echo [+] Advanced gaming optimizations...

:: NOTE: GPU optimizations are handled by GPUTweaks (AMD/NVIDIA driver tweaks, shader cache, ULPS)

:: Static registry values moved to Configuration\Tasks\final.yml (logged by AME, checked by tools\lint_playbook.py):
::   - Network Gaming Optimizations
::     (GamingQoS policy value removed: not a Windows setting)

:: CPU Gaming Optimizations
echo [+] CPU gaming optimizations...

:: USB Gaming Optimizations - REMOVED by policy (USB left 100% stock: no
:: NoExtraBufferRoom, no GlobalDisableSerNumGen, no USBXHCI/usbflags writes).

:: disable suggestions in the search box and in search home
echo [+] Disable suggestions in the search box and in search home
:: (per-user value(s) moved to Configuration\Tasks\final.yml: !registryValue reaches every user profile, Default included)

:: Static registry values moved to Configuration\Tasks\final.yml (logged by AME, checked by tools\lint_playbook.py):
::   - disable system responsiveness diagnostics
::   - disable windows boot performance diagnostics
::   - disable memory leak diagnostics
::   - disable shutdown performance diagnostics
::   - Disable Home etc in file explorer
::     (per-user value(s) moved to Configuration\Tasks\final.yml: !registryValue reaches every user profile, Default included)

set "UH_PSM=%~dp0..\LexBoosTOS\Scripts\Modules\UserHives.psm1"
if not exist "%UH_PSM%" set "UH_PSM=%SystemRoot%\LexBoosTOS\Scripts\Modules\UserHives.psm1"
echo [+] Checking chassis + PnP for touch/touchpad/I2C HID devices...
powershell -NoP -Command ^
  "$skip=$false; " ^
  "$chassis=Get-CimInstance Win32_SystemEnclosure -EA 0 ^| Select-Object -ExpandProperty ChassisTypes; " ^
  "$mobileTypes=@(8,9,10,11,12,14,18,21,30,31); " ^
  "if($chassis -and ($chassis ^| Where-Object {$mobileTypes -contains $_})){ 'CHASSIS_LAPTOP'; $skip=$true }; " ^
  "if(-not $skip){ " ^
    "$touchPnP=Get-PnpDevice -Class 'HIDClass','Pen' -Status OK -EA 0 ^| Where-Object{ " ^
      "$_.FriendlyName -match 'Touch|Touchpad|TouchPad|Pen|Stylus|Digitizer|I2C HID|ELAN|Synaptics|ALPS' " ^
    "}; " ^
    "$touchWMI=Get-CimInstance Win32_PointingDevice -EA 0 ^| Where-Object{ " ^
      "$_.Name -match 'Touch|Touchpad|TouchPad|HID|I2C HID|ELAN|Synaptics|ALPS' " ^
    "}; " ^
    "$i2cHID=Get-PnpDevice -Class 'HIDClass','I2C' -Status OK -EA 0 ^| Where-Object{ " ^
      "$_.FriendlyName -match 'I2C HID|HID\\-compliant' -or $_.DeviceID -match 'HID\\{000018' " ^
    "}; " ^
    "if($touchPnP -or $touchWMI -or $i2cHID){ 'PNP_TOUCH_OR_TOUCHPAD'; $skip=$true } " ^
  "}; " ^
  "exit ([int]$skip)" >nul 2>&1
if %errorlevel% equ 1 (
    echo [SKIP] Laptop chassis or touch/touchpad/I2C HID device detected - preserving input
) else (
    echo [OK] Desktop with no touch/touchpad - applying cosmetic touch/tablet UI tweaks
    rem Per-user values: every user profile (logged-on accounts, other accounts loaded by AME,
    rem Default profile for accounts created later) - list from UserHives.psm1.
    for /f "usebackq delims=" %%H in (`powershell -NoP -EP Bypass -Command "Import-Module '%UH_PSM%' -DisableNameChecking; Get-UserHiveNames 6>$null 3>$null"`) do (
        reg add "HKU\%%H\Control Panel\Accessibility" /v "TouchFeedback" /t REG_DWORD /d 0 /f >nul 2>&1
        reg add "HKU\%%H\Control Panel\Desktop" /v "TouchGestureSetting" /t REG_DWORD /d 0 /f >nul 2>&1
        rem Fucking Win+V clipboard history shortcut fixed by Alcopsy
        reg delete "HKU\%%H\SOFTWARE\Microsoft\TabletTip\1.7" /v "DisableNewKeyboardExperience" /f >nul 2>&1
        reg add "HKU\%%H\SOFTWARE\Microsoft\TabletTip\1.7" /v "EnableCompatibilityKeyboard" /t REG_DWORD /d 0 /f >nul 2>&1
        reg add "HKU\%%H\SOFTWARE\Microsoft\TabletTip\1.7" /v "EnableDesktopModeAutoInvoke" /t REG_DWORD /d 0 /f >nul 2>&1
        reg add "HKU\%%H\SOFTWARE\Microsoft\TabletTip\1.7" /v "KeyboardLayoutPreference" /t REG_DWORD /d 0 /f >nul 2>&1
        reg add "HKU\%%H\SOFTWARE\Microsoft\TabletTip\1.7" /v "UserKeyboardScalingFactor" /t REG_DWORD /d 0 /f >nul 2>&1
        reg add "HKU\%%H\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\TouchMode" /v "ShowTouchModeButton" /t REG_DWORD /d 0 /f >nul 2>&1
        reg add "HKU\%%H\SOFTWARE\Microsoft\Windows\CurrentVersion\PenWorkspace" /v "PenWorkspaceButtonDesiredVisibility" /t REG_DWORD /d 0 /f >nul 2>&1
        reg add "HKU\%%H\SOFTWARE\Microsoft\Wisp\Pen\Flicks" /v "EnableFlicks" /t REG_DWORD /d 0 /f >nul 2>&1
        reg add "HKU\%%H\SOFTWARE\Microsoft\Wisp\Pen\PenFeedback" /v "TurnOnPressAndHold" /t REG_DWORD /d 0 /f >nul 2>&1
    )
    reg unload "HKU\LexBoosT_DefaultUser" >nul 2>&1
rem (2026-08-10) TurnOffTouchInput=1 and PenService Start=4 were REMOVED: they disabled
rem real touchscreens. The guard is not language-independent ("Ecran tactile compatible
rem HID" matches no keyword on FR systems) and misses USB touch monitors plugged in later.
)

goto :eof

:: ################################################
:: SECURITY & PRIVACY (formerly FINALIZE3.CMD)
:: ################################################

:SecurityPrivacy
echo.
echo ================================================
echo SECURITY - PRIVACY
echo ================================================

:: Static registry values moved to Configuration\Tasks\final.yml (logged by AME, checked by tools\lint_playbook.py):
::   - Prevent DLL hijacking
::   - Block anonymous enumeration of SAM accounts
::   - Restrict anonymous enumeration of shares
::   - Keep last user
::   - Disable Shared Experiences
::   - Disable auto-reboot after Windows updates
::   - Disable Ink Workspace

:: Disable foreground lock
echo [+] Disabling foreground lock...
:: (per-user value(s) moved to Configuration\Tasks\final.yml: !registryValue reaches every user profile, Default included)

:: Static registry values moved to Configuration\Tasks\final.yml (logged by AME, checked by tools\lint_playbook.py):
::   - Disable auto-runs
::   - Disable remote shared folders

:: Disable app launch tracking
echo [+] Disabling app launch tracking...
:: (per-user value(s) moved to Configuration\Tasks\final.yml: !registryValue reaches every user profile, Default included)

:: Disable Advertising
echo [+] Disabling advertising...
:: Deny access to account info
echo [+] Denying access to account info...
:: (per-user value(s) moved to Configuration\Tasks\final.yml: !registryValue reaches every user profile, Default included)

:: Keep access to radios (Bluetooth/Wi-Fi toggle required by Settings)
echo [+] Preserving access to radios...
:: (per-user value(s) moved to Configuration\Tasks\final.yml: !registryValue reaches every user profile, Default included)

:: Deny access to diagnostics
echo [+] Denying access to diagnostics...
:: (per-user value(s) moved to Configuration\Tasks\final.yml: !registryValue reaches every user profile, Default included)

:: Deny access to contacts
echo [+] Denying access to contacts...
:: (per-user value(s) moved to Configuration\Tasks\final.yml: !registryValue reaches every user profile, Default included)

:: Deny access to calendar
echo [+] Denying access to calendar...
:: (per-user value(s) moved to Configuration\Tasks\final.yml: !registryValue reaches every user profile, Default included)

:: Deny access to call history
echo [+] Denying access to call history...
:: (per-user value(s) moved to Configuration\Tasks\final.yml: !registryValue reaches every user profile, Default included)

:: Deny access to email
echo [+] Denying access to email...
:: (per-user value(s) moved to Configuration\Tasks\final.yml: !registryValue reaches every user profile, Default included)

:: Deny access to tasks
echo [+] Denying access to tasks...
:: (per-user value(s) moved to Configuration\Tasks\final.yml: !registryValue reaches every user profile, Default included)

:: Disable suggestions
echo [+] Disabling suggestions...
:: (per-user value(s) moved to Configuration\Tasks\final.yml: !registryValue reaches every user profile, Default included)

:: Static registry values moved to Configuration\Tasks\final.yml (logged by AME, checked by tools\lint_playbook.py):
::   - Disable delivery optimizations
::   - Enable startup scripts async
::   - Fix disappearing cursor
::   - Stop license checking on every startup
::     NOTE: NoGenTicket=1 breaks Microsoft Account login chain set to 0 instead (handled by privacy.yml)
::   - Disable Bluetooth ads
::   - Hide most used apps in Start menu
::   - Disable KB4524752 support notifications
::   - Disable Microsoft Peer-to-Peer Networking Services

:: (Removed: deleting the logon-screen "Keyboard Layout\Preload" would put the logon
::  screen back to US QWERTY for AZERTY/other layouts. The path was also invalid.)

:: Static registry values moved to Configuration\Tasks\final.yml (logged by AME, checked by tools\lint_playbook.py):
::   - Add new templates
::   - Restrict Anonymous Access

:: (Restrict Anonymous Enumeration of Shares: RestrictAnonymous=1 is set above, with the other Lsa values)

:: Static registry values moved to Configuration\Tasks\final.yml (logged by AME, checked by tools\lint_playbook.py):
::   - disable troubleshooting
::   - disable online troubleshooting

goto :eof

:: ################################################
:: SYSTEM CLEANUP (formerly FINALIZE4.CMD)
:: ################################################

:SystemCleanup
echo.
echo ================================================
echo SYSTEM CLEANUP
echo ================================================

:: Remove update health tools
echo [+] Removing update health tools...
msiexec /X{43D501A5-E5E3-46EC-8F33-9E15D2A2CBD5} /qn /norestart >NUL 2>nul
reg delete "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\UpdateHealthTools" /f >NUL 2>nul
reg delete "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\rempl" /f >NUL 2>nul
reg delete "HKLM\SOFTWARE\Microsoft\CloudManagedUpdate" /f >NUL 2>nul
rmdir /s /q "%ProgramW6432%\\Microsoft Update Health Tools" >NUL 2>nul

:: Remove PC health check
echo [+] Removing PC health check...
msiexec /X{804A0628-543B-4984-896C-F58BF6A54832} /qn /norestart >NUL 2>nul
rmdir /s /q "%ProgramW6432%\\PCHealthCheck" >NUL 2>nul

:: Remove Windows installation assistant
echo [+] Removing Windows installation assistant...
"%ProgramFiles(x86)%\WindowsInstallationAssistant\Windows10UpgraderApp.exe" /SunValley /ForceUninstall >NUL 2>nul
rmdir /s /q "%ProgramFiles(x86)%\WindowsInstallationAssistant" >NUL 2>nul

:: Remove default user accounts (check existence first to avoid NET HELPMSG 2221 stderr)
echo [+] Removing default user accounts...
net user defaultuser0 >nul 2>&1 && net user defaultuser0 /delete >nul 2>&1
net user defaultuser1 >nul 2>&1 && net user defaultuser1 /delete >nul 2>&1
net user defaultuser100000 >nul 2>&1 && net user defaultuser100000 /delete >nul 2>&1

:: NOTE: RAM compression is handled by gaming.yml (conditional 16GB+)
:: PageCombining is disabled here for systems that passed the RAM check
powershell -NoProfile -Command "Disable-MMAgent -PageCombining -ErrorAction SilentlyContinue" >nul 2>&1
:: Application launch prefetching ON (SysMain): apps open faster from the 2nd launch on.
powershell -NoProfile -Command "Enable-MMAgent -ApplicationLaunchPrefetching -ErrorAction SilentlyContinue" >nul 2>&1

:: Static registry values moved to Configuration\Tasks\final.yml (logged by AME, checked by tools\lint_playbook.py):
::   - Configure Shutdown Event Tracker

goto :eof

:: ################################################
:: EVENT LOGS, QoS, REGISTRY CLEANUP, WELCOME PANEL (formerly FINALIZE5.CMD)
:: ################################################

:EventLogs
echo.
echo ================================================
echo EVENT LOGS CONFIGURATION
echo ================================================
echo [+] Configuring event logs...
wevtutil sl Microsoft-Windows-SleepStudy/Diagnostic /e:false >NUL 2>nul
wevtutil sl Microsoft-Windows-Kernel-Processor-Power/Diagnostic /e:false >NUL 2>nul
wevtutil sl Microsoft-Windows-UserModePowerService/Diagnostic /e:false >NUL 2>nul

:: Disable WINEVT ANALYTIC and DEBUG channels only (Type 2/3): these are the high-volume
:: tracing channels. Admin/Operational channels (Task Scheduler, Defender, PowerShell, Kernel-PnP,
:: ...) stay as Windows set them: they cost almost nothing and are needed to diagnose issues.
echo [+] Disabling WINEVT analytic/debug channels...
powershell -NoProfile -Command ^
  "try { " ^
  "  $root = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SOFTWARE\Microsoft\Windows\CurrentVersion\WINEVT\Channels', $true); " ^
  "  if ($root) { " ^
  "    foreach ($name in $root.GetSubKeyNames()) { " ^
  "      $sub = $null; " ^
  "      try { " ^
  "        $sub = $root.OpenSubKey($name, $true); " ^
  "        if ($sub -and ($sub.GetValue('Enabled') -eq 1) -and (@(2,3) -contains [int]$sub.GetValue('Type', 0))) { $sub.SetValue('Enabled', 0, 'DWord') } " ^
  "      } catch {} finally { if ($sub) { $sub.Close() } } " ^
  "    } " ^
  "    $root.Close() " ^
  "  } " ^
  "} catch {}" >nul 2>&1
echo [OK] WINEVT analytic/debug channels disabled
goto :eof

:QoSConfig
echo.
echo ================================================
echo QoS CONFIGURATION
echo ================================================
:: The old "Bufferbloat" startup task launched PowerShell at every boot, deleted ALL
:: QoS policies and set DSCP marks that home routers ignore. Removed (also on upgrade).
echo [+] Removing legacy Bufferbloat QoS startup task...
schtasks /Delete /TN "Bufferbloat" /F >nul 2>&1
echo [OK] Legacy QoS task removed
goto :eof

:RegistryCleanup
echo.
echo ================================================
echo REGISTRY CLEANUP
echo ================================================
:: Registry: Windows Update Orchestrator
reg add "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Orchestrator\UScheduler\DevHomeUpdate" /f >NUL 2>nul
reg add "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Orchestrator\UScheduler\OutlookUpdate" /v "workCompleted" /t REG_DWORD /d "1" /f >NUL 2>nul
reg delete "HKLM\SOFTWARE\Microsoft\WindowsUpdate\Orchestrator\UScheduler_Oobe\OutlookUpdate" /f >NUL 2>nul
reg delete "HKLM\SOFTWARE\Microsoft\WindowsUpdate\Orchestrator\UScheduler_Oobe\DevHomeUpdate" /f >NUL 2>nul
:: Driver Install kept enabled required for CUDA/TensorRT driver updates
schtasks /Change /TN "\Microsoft\Windows\UpdateOrchestrator\Driver Install" /Enable >NUL 2>nul
echo [OK] Registry cleanup complete
goto :eof

:WelcomePanelCleanup
set "OEM_VERSION="
for /f "tokens=2,*" %%a in ('reg query "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\OEMInformation" /v Model 2^>nul ^| find "Model"') do (
    for /f "tokens=3" %%v in ("%%b") do set "OEM_VERSION=%%v"
)
if not defined OEM_VERSION goto :eof
echo %OEM_VERSION% | findstr /i "^26\.10" >nul
if %errorlevel% neq 0 goto :eof
if exist "C:\ProgramData\LexBoosTOS\Welcome" rmdir /s /q "C:\ProgramData\LexBoosTOS\Welcome" 2>nul
schtasks /delete /tn "LexBoosT OS - Welcome" /f >nul 2>&1
goto :eof
