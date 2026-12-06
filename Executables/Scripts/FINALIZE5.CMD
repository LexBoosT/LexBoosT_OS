@echo off
setlocal enabledelayedexpansion

:: ================================================
:: FINALIZE5.CMD - EVENT LOGS, QoS, REGISTRY CLEANUP
:: Scheduled tasks moved to SCHEDULED-TASKS-DISABLE.PS1
:: ================================================

call :CheckAdmin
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
)
echo [OK] Administrator privileges confirmed
goto :eof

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

