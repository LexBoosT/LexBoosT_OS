@echo off
setlocal EnableExtensions DisableDelayedExpansion
:: takeown-lang.bat - Language-aware takeown + icacls, with safety guards
:: Usage: takeown-lang.bat <path> [file|dir]   (type auto-detected when omitted)
:: Guards: refuses drive roots and critical system folders, asks for confirmation.
:: Detects system32 binary language and uses the correct /d letter.

set "TARGET=%~f1"
if not defined TARGET (echo Usage: %~nx0 ^<path^> [file^|dir] & exit /b 1)
if "%TARGET:~-1%"=="\" set "TARGET=%TARGET:~0,-1%"
if not exist "%TARGET%" (echo Introuvable : "%TARGET%" & exit /b 1)

set "MODE=%~2"
if not defined MODE if exist "%TARGET%\*" (set "MODE=dir") else (set "MODE=file")

:: --- Safety guards: never on a drive root or a critical system folder ---
if "%TARGET:~1%"==":" goto :refuse
for %%P in ("%SystemRoot%" "%SystemRoot%\System32" "%SystemRoot%\SysWOW64" "%SystemRoot%\WinSxS" "%ProgramFiles%" "%ProgramFiles(x86)%" "%ProgramFiles%\WindowsApps" "%ProgramData%" "%SystemDrive%\Users" "%USERPROFILE%") do if /i "%TARGET%"=="%%~P" goto :refuse

:: --- Confirmation ---
echo.
echo   Cible : "%TARGET%"  [%MODE%]
if /i "%MODE%"=="dir" echo   ATTENTION : traitement RECURSIF de tout le contenu du dossier.
echo   Proprietaire = utilisateur courant ; Administrateurs = Controle total.
echo.
set "ANSWER="
set /p "ANSWER=Taper OUI pour confirmer : "
if /i not "%ANSWER%"=="OUI" (echo Annule. & exit /b 2)

:: --- Detect system binary language (system32 locale, NOT display language) ---
set "SYS_LANG="
for /f "tokens=3 delims= " %%a in ('reg query "HKLM\SYSTEM\CurrentControlSet\Control\Nls\Language" /v Default 2^>nul') do set "SYS_LANG=%%a"

:: --- Map locale (LCID) to takeown /d letter ---
:: Default: Y (English - also fallback for CJK/other locales
:: where system32 binaries are typically English)
set "D=Y"
if /i "%SYS_LANG%"=="040c" set "D=O"
:: 040c French (Oui)
if /i "%SYS_LANG%"=="0407" set "D=J"
:: 0407 German (Ja)
if /i "%SYS_LANG%"=="040a" set "D=S"
:: 040a Spanish (Si)
if /i "%SYS_LANG%"=="0410" set "D=S"
:: 0410 Italian (Si)
if /i "%SYS_LANG%"=="0416" set "D=S"
:: 0416 Portuguese BR (Sim)
if /i "%SYS_LANG%"=="0816" set "D=S"
:: 0816 Portuguese PT (Sim)
if /i "%SYS_LANG%"=="0413" set "D=J"
:: 0413 Dutch (Ja)
if /i "%SYS_LANG%"=="041d" set "D=J"
:: 041d Swedish (Ja)
if /i "%SYS_LANG%"=="0414" set "D=J"
:: 0414 Norwegian (Ja)
if /i "%SYS_LANG%"=="0406" set "D=J"
:: 0406 Danish (Ja)
if /i "%SYS_LANG%"=="040b" set "D=K"
:: 040b Finnish (Kylla)
if /i "%SYS_LANG%"=="0415" set "D=T"
:: 0415 Polish (Tak)
if /i "%SYS_LANG%"=="041f" set "D=E"
:: 041f Turkish (Evet)
if /i "%SYS_LANG%"=="040e" set "D=I"
:: 040e Hungarian (Igen)
if /i "%SYS_LANG%"=="0405" set "D=A"
:: 0405 Czech (Ano)
if /i "%SYS_LANG%"=="0401" set "D=Y"
:: 0401 Arabic (fallback - system32 often English)

:: --- Run takeown ---
if /i "%MODE%"=="dir" (
    takeown /f "%TARGET%" /r /d %D%
) else (
    takeown /f "%TARGET%"
)

:: --- Run icacls ---
if /i "%MODE%"=="dir" (
    icacls "%TARGET%" /grant *S-1-5-32-544:F /t /c /l /q
) else (
    icacls "%TARGET%" /grant *S-1-5-32-544:F /c /l
)

endlocal
exit /b 0

:refuse
echo.
echo   REFUS : "%TARGET%" est un lecteur ou un dossier systeme critique.
echo   Prendre possession ici casserait les droits de Windows (TrustedInstaller).
endlocal
exit /b 3
