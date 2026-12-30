#Requires -Version 5.1

[CmdletBinding()]
param()

$ErrorActionPreference = 'Continue'

function Write-Log {
    param([string]$Status, [string]$Message)
    Write-Host "[$Status] $Message"
}

Write-Host '============================================'
Write-Host '       Kill Processes Pre-Setup'
Write-Host '============================================'

$phase1 = @(
    'TodoListManager',
    'SetTimerResolution',
    'LexBoosT_Ram_Cleaner',
    'LexBoost_Launcher',
    'HideIcons_Desktop',
    'Discord',
    'Steam',
    'EpicGamesLauncher',
    'Origin',
    'Battle.net',
    'INSTALLSOFTS',
    'LexSnip',
    'LexClock',
    'LexFileOps',
    'LexIconTheme',
    'AutoHideMouseCursor_x64',
	'CustomCursorHdrFix'
)

foreach ($proc in $phase1) {
    $p = Get-Process -Name $proc -ErrorAction SilentlyContinue
    if ($p) {
        Stop-Process -Name $proc -Force -ErrorAction SilentlyContinue
        Write-Log '-' "Killed: $proc"
    } else {
        Write-Log '+' "Not running: $proc"
    }
}

# LexFileOpsHook.dll (LexFileOps.exe) et LexIconThemeHook.dll (LexIconTheme.exe, avec ses packs d'icônes) sont injectées dans
# explorer.exe (et peuvent l'être ailleurs) : tant qu'un processus en garde une chargée, le fichier est verrouillé et la copie de LexBoosTOS échoue. On arrête chaque processus qui la contient.
$hookDlls = 'LexFileOpsHook.dll', 'LexIconThemeHook.dll'
$self = $PID
foreach ($p in (Get-Process -ErrorAction SilentlyContinue)) {
    if ($p.Id -eq $self -or $p.Id -le 4) { continue }
    $loaded = $null
    try { $loaded = ($p.Modules | Where-Object { $_.ModuleName -in $hookDlls }).ModuleName } catch { }
    if ($loaded) {
        Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
        Write-Log '-' "Killed (holds $($loaded -join ', ')): $($p.ProcessName) [$($p.Id)]"
    }
}
Start-Sleep -Milliseconds 500

$phase2 = @(
    'SearchApp',
    'SearchHost',
    'RuntimeBroker',
    'TextInputHost',
    'ShellExperienceHost',
    'backgroundTaskHost',
    'Widgets'
)

foreach ($proc in $phase2) {
    $p = Get-Process -Name $proc -ErrorAction SilentlyContinue
    if ($p) {
        Stop-Process -Name $proc -Force -ErrorAction SilentlyContinue
        Write-Log '-' "Killed: $proc"
    } else {
        Write-Log '+' "Not running: $proc"
    }
}

Write-Host '============================================'
Write-Host '       Done!'
Write-Host '============================================'

exit 0
