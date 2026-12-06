#Requires -Version 5.1
# =============================================================================
# LexBoosT OS - Ultimate Disk Cleanup (engine)
# -----------------------------------------------------------------------------
# Self-contained WPF selection window (dark theme, FR/EN) + deep-clean pipeline.
# Integrated from :
#   - original LexBoosT Ultimate_Disk_Cleanup engine
#   - Cleanup-Windows-Senior v6.3.0 (denfry - https://github.com/denfry/WindowsClean)
# No project, no dependencies. Requires PowerShell 5.1 + WPF (built-in).
# =============================================================================
#
# Usage (no interaction required):
#   .\Ultimate_Disk_Cleanup.ps1 -All                -> BASE + EXTRAS, no selection window
#   .\Ultimate_Disk_Cleanup.ps1 -All -IncludeRisky  -> every category, RISKY tier included
#   .\Ultimate_Disk_Cleanup.ps1 -All -Silent        -> same, result window auto-closed
#
param(
    [switch]$All,          # select BASE + EXTRAS, skip the WPF selection window
    [switch]$IncludeRisky, # with -All: also select the RISKY tier
    [switch]$Silent        # do not show the final result window
)

$ErrorActionPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$script:ok = 0; $script:skip = 0; $script:fail = 0

function Banner { param([string]$Title)
    Write-Host ''
    Write-Host ('=' * 66) -ForegroundColor DarkCyan
    Write-Host ('   ' + $Title) -ForegroundColor Cyan
    Write-Host ('=' * 66) -ForegroundColor DarkCyan
}
function Step  { param([string]$T) Write-Host ('   -> ' + $T) -ForegroundColor Yellow }
function Ok    { param([string]$T) Write-Host ('   [OK]   ' + $T) -ForegroundColor Green; $script:ok++ }
function Skip  { param([string]$T) Write-Host ('   [SKIP] ' + $T) -ForegroundColor DarkYellow; $script:skip++ }
function Fail  { param([string]$T) Write-Host ('   [FAIL] ' + $T) -ForegroundColor Red; $script:fail++ }
# Empties a folder but keeps it: Windows, installers and services expect Temp,
# SoftwareDistribution\Download, Prefetch... to exist. -OlderThanHours keeps
# recent items (files an installer may be using right now).
function Clear-Folder([string]$Path, [int]$OlderThanHours = 0) {
    if (-not $Path) { return }
    $p = [Environment]::ExpandEnvironmentVariables($Path)
    if (-not (Test-Path -LiteralPath $p -PathType Container)) { return }
    $limit = (Get-Date).AddHours(-$OlderThanHours)
    Get-ChildItem -LiteralPath $p -Force -EA SilentlyContinue | ForEach-Object {
        if ($OlderThanHours -gt 0 -and $_.LastWriteTime -gt $limit) { return }
        Remove-Item -LiteralPath $_.FullName -Recurse -Force -EA SilentlyContinue
    }
}
# Removes the folder itself (Windows.old, FOUND.000...)
function Remove-Folder([string]$Path) {
    if (-not $Path) { return }
    $p = [Environment]::ExpandEnvironmentVariables($Path)
    if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Recurse -Force -EA SilentlyContinue }
}
# File name may hold wildcards (*.log); a '\**\' segment means "any subfolder"
function Clear-File([string]$Path) {
    $p = [Environment]::ExpandEnvironmentVariables($Path)
    $recurse = $p.Contains('\**\')
    if ($recurse) { $p = $p.Replace('\**\', '\') }
    $dir  = Split-Path -Path $p -Parent
    $leaf = Split-Path -Path $p -Leaf
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { return }
    Get-ChildItem -LiteralPath $dir -Filter $leaf -File -Force -Recurse:$recurse -EA SilentlyContinue |
        ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force -EA SilentlyContinue }
}
# Non-null when Windows is installing or waiting to finish an update: touching
# its caches at that moment is what corrupts the component store (0x800f0831).
function Get-ServicingBusyReason {
    $cbs = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing'
    if (Test-Path -LiteralPath "$cbs\RebootPending")   { return 'reboot pending (CBS)' }
    if (Test-Path -LiteralPath "$cbs\PackagesPending") { return 'packages pending (CBS)' }
    if (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') { return 'reboot required (Windows Update)' }
    if (Test-Path -LiteralPath "$env:SystemRoot\WinSxS\pending.xml") { return 'pending.xml present' }
    if (Get-Process -Name TiWorker, SetupHost, SetupPrep -EA SilentlyContinue) { return 'an installation is running' }
    return $null
}
function Get-DiskFree([string]$Drive) {
    $dev = $Drive + ':'
    # Fresh read straight from the disk (CIM) — Get-PSDrive can return cached
    # drive info, which is what made the "freed space" delta read as 0.
    $d = Get-CimInstance -ClassName Win32_LogicalDisk -Filter ("DeviceID='{0}'" -f $dev) -EA SilentlyContinue
    if ($d -and $d.FreeSpace) { return [math]::Round($d.FreeSpace / 1GB, 2) }
    $f = Get-PSDrive -Name $Drive -PSProvider FileSystem -EA SilentlyContinue
    if ($f) { return [math]::Round($f.Free / 1GB, 2) }
    return 0
}
function Clear-ChromiumUserData([string]$UD) {
    if (-not (Test-Path -LiteralPath $UD)) { return }
    Get-ChildItem -LiteralPath $UD -Directory -EA SilentlyContinue | ForEach-Object {
        foreach ($sub in 'Cache', 'Code Cache', 'GPUCache', 'Service Worker\CacheStorage') {
            Clear-Folder (Join-Path $_.FullName $sub)
        }
    }
}

# =============================================================================
#  LOCALIZATION  (French if the system is French, English otherwise)
# =============================================================================
$isFrench = (Get-Culture).Name -like 'fr*'

$L = @{}
if ($isFrench) {
    $L.title     = 'Nettoyage profond du disque'
    $L.subtitle  = 'LEXBOOST OS'
    $L.tagline   = 'CHOISIS CE QU' + [char]39 + 'IL FAUT NETTOYER'
    $L.gBasis    = 'BASE'
    $L.gExtra    = 'EXTRAS'
    $L.gRisk     = 'A RISQUE'
    $L.btnAll    = 'Tout'
    $L.btnNone   = 'Rien'
    $L.btnScan   = 'Analyser'
    $L.btnCancel = 'Annuler'
    $L.btnGo     = 'NETTOYER'
    $L.scanBusy  = 'Analyse...'
    $L.scanTitle = 'Analyse du disque'
    $L.scanOk    = 'Espace récupérable détecté : {0} GB'
    $L.scanTo    = 'Analyse interrompue après 120 s. Réessayez.'
    $L.scanDet   = 'Détail par catégorie :'
    $L.doneTitle = 'Nettoyage termine'
    $L.doneSub   = 'LexBoosT OS - Ultimate Disk Cleanup'
    $L.sOk       = 'operations reussies'
    $L.sSkip     = 'sautees / verrouillees'
    $L.sFail     = 'en echec'
    $L.sFree     = 'espace liberé sur C:'
    $L.btnOk     = 'OK'
    $L.items = @(
        @{ k='temp';      g=0; fr='Fichiers temporaires (systeme + tous profils)';            en='Temporary files (system + all profiles)' },
        @{ k='logs';      g=0; fr='Logs systeme (Windows, Update, IIS)';                       en='System logs (Windows, Update, IIS)' },
        @{ k='browsers';  g=0; fr='Caches navigateurs (Chrome, Edge, Firefox, Brave, Opera, Yandex)'; en='Browser caches (Chrome, Edge, Firefox, Brave, Opera, Yandex)' },
        @{ k='thumbs';    g=0; fr='Caches vignettes / icones';                                 en='Thumbnail & icon caches' },
        @{ k='recycle';   g=0; fr='Corbeille';                                                 en='Recycle Bin' },
        @{ k='mru';       g=0; fr='Historique fichiers recents (registre)';                    en='Recent files history (registry)' },
        @{ k='wu';        g=0; fr='Windows Update (cache) + historique Defender';              en='Windows Update (cache) + Defender history' },
        @{ k='dev';       g=1; fr='Caches dev (npm, pip, yarn, NuGet, VS Code, gradle)';       en='Dev caches (npm, pip, yarn, NuGet, VS Code, gradle)' },
        @{ k='msg';       g=1; fr='Caches messagerie/media (Teams, Discord, Slack, Spotify)';  en='Messenger/media caches (Teams, Discord, Slack, Spotify)' },
        @{ k='shaders';   g=1; fr='Caches shaders (D3D / NVIDIA)';                             en='Shader caches (D3D / NVIDIA)' },
        @{ k='wer';       g=1; fr='Rapports d' + [char]39 + 'erreurs (WER + crash dumps)';     en='Error reports (WER + crash dumps)' },
        @{ k='cleanmgr';  g=1; fr='Disk Cleanup (cleanmgr - cache volume)';                    en='Disk Cleanup (cleanmgr - volume cache)' },
        @{ k='prefetch';  g=1; fr='Prefetch (allonge le prochain demarrage)';                  en='Prefetch (slower next boot)' },
        @{ k='disks';     g=1; fr='Junk sur tous les disques (Temp, tmp, FOUND.*)';            en='Junk on all disks (Temp, tmp, FOUND.*)' },
        @{ k='dangerous'; g=2; fr='Windows.old + restes d' + [char]39 + 'upgrade (dangerous)'; en='Windows.old + upgrade leftovers (dangerous)' },
        @{ k='sfc';       g=2; fr='Reparation Windows (DISM + SFC, lent)';                     en='Windows repair (DISM + SFC, slow)' },
        @{ k='rp';        g=2; fr='Anciens points de restauration';                            en='Old restore points' }
    )
} else {
    $L.title     = 'Ultimate Disk Cleanup'
    $L.subtitle  = 'LEXBOOST OS'
    $L.tagline   = 'CHOOSE WHAT TO CLEAN'
    $L.gBasis    = 'BASIS'
    $L.gExtra    = 'EXTRAS'
    $L.gRisk     = 'RISKY'
    $L.btnAll    = 'All'
    $L.btnNone   = 'None'
    $L.btnScan   = 'Analyze'
    $L.btnCancel = 'Cancel'
    $L.btnGo     = 'CLEAN'
    $L.scanBusy  = 'Scanning...'
    $L.scanTitle = 'Disk analysis'
    $L.scanOk    = 'Reclaimable space detected: {0} GB'
    $L.scanTo    = 'Scan timed out after 120s. Try again.'
    $L.scanDet   = 'Breakdown by category:'
    $L.doneTitle = 'Cleanup finished'
    $L.doneSub   = 'LexBoosT OS - Ultimate Disk Cleanup'
    $L.sOk       = 'operations succeeded'
    $L.sSkip     = 'skipped / locked'
    $L.sFail     = 'failed'
    $L.sFree     = 'free space reclaimed on C:'
    $L.btnOk     = 'OK'
    $L.items = @(
        @{ k='temp';      g=0; fr='Fichiers temporaires (systeme + tous profils)';            en='Temporary files (system + all profiles)' },
        @{ k='logs';      g=0; fr='Logs systeme (Windows, Update, IIS)';                       en='System logs (Windows, Update, IIS)' },
        @{ k='browsers';  g=0; fr='Caches navigateurs (Chrome, Edge, Firefox, Brave, Opera, Yandex)'; en='Browser caches (Chrome, Edge, Firefox, Brave, Opera, Yandex)' },
        @{ k='thumbs';    g=0; fr='Caches vignettes / icones';                                 en='Thumbnail & icon caches' },
        @{ k='recycle';   g=0; fr='Corbeille';                                                 en='Recycle Bin' },
        @{ k='mru';       g=0; fr='Historique fichiers recents (registre)';                    en='Recent files history (registry)' },
        @{ k='wu';        g=0; fr='Windows Update (cache) + historique Defender';              en='Windows Update (cache) + Defender history' },
        @{ k='dev';       g=1; fr='Caches dev (npm, pip, yarn, NuGet, VS Code, gradle)';       en='Dev caches (npm, pip, yarn, NuGet, VS Code, gradle)' },
        @{ k='msg';       g=1; fr='Caches messagerie/media (Teams, Discord, Slack, Spotify)';  en='Messenger/media caches (Teams, Discord, Slack, Spotify)' },
        @{ k='shaders';   g=1; fr='Caches shaders (D3D / NVIDIA)';                             en='Shader caches (D3D / NVIDIA)' },
        @{ k='wer';       g=1; fr='Rapports d' + [char]39 + 'erreurs (WER + crash dumps)';     en='Error reports (WER + crash dumps)' },
        @{ k='cleanmgr';  g=1; fr='Disk Cleanup (cleanmgr - cache volume)';                    en='Disk Cleanup (cleanmgr - volume cache)' },
        @{ k='prefetch';  g=1; fr='Prefetch (allonge le prochain demarrage)';                  en='Prefetch (slower next boot)' },
        @{ k='disks';     g=1; fr='Junk sur tous les disques (Temp, tmp, FOUND.*)';            en='Junk on all disks (Temp, tmp, FOUND.*)' },
        @{ k='dangerous'; g=2; fr='Windows.old + restes d' + [char]39 + 'upgrade (dangerous)'; en='Windows.old + upgrade leftovers (dangerous)' },
        @{ k='sfc';       g=2; fr='Reparation Windows (DISM + SFC, lent)';                     en='Windows repair (DISM + SFC, slow)' },
        @{ k='rp';        g=2; fr='Anciens points de restauration';                            en='Old restore points' }
    )
}
$grpName = @($L.gBasis, $L.gExtra, $L.gRisk)

# =============================================================================
#  WPF SELECTION WINDOW
#  Skipped entirely when -All is passed (non-blocking usage)
# =============================================================================
$freeBefore = Get-DiskFree 'C'
Write-Host ''
Write-Host ('   Free space before : ' + $freeBefore + ' GB on C:') -ForegroundColor DarkGray
Write-Host ''

Add-Type -AssemblyName @('PresentationFramework', 'PresentationCore', 'WindowsBase')

# --- Responsive helpers (small screens / high DPI) ------------------------------
# Shrink a font size until the text fits within MaxWidth (px); never below MinSize.
function Get-FitFontSize([string]$Text, [string]$Family, [double]$MaxSize, [double]$MinSize, [double]$MaxWidth) {
    try {
        $bmp      = New-Object System.Drawing.Bitmap(1, 1)
        $graphics = [System.Drawing.Graphics]::FromImage($bmp)
        $fam      = New-Object System.Drawing.FontFamily($Family)
        $layout   = New-Object System.Drawing.SizeF(4096.0, 512.0)
        $size     = $MaxSize
        while ($size -gt $MinSize) {
            $font = New-Object System.Drawing.Font($fam, $size, [System.Drawing.FontStyle]::Bold)
            $rect = $graphics.MeasureString($Text, $font, $layout)
            if ($rect.Width -le $MaxWidth) { break }
            $size = [math]::Round($size * 0.94, 2)
        }
        [double][math]::Max($size, $MinSize)
    } catch {
        [double]$MaxSize
    }
}

if (-not $All) {
$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        Title="__TITLE__" Width="840" Height="830"
        WindowStyle="None" ResizeMode="NoResize" ShowInTaskbar="True"
        WindowStartupLocation="CenterScreen" AllowsTransparency="True"
        Background="Transparent">
    <Border CornerRadius="18" Background="#F00A1220" BorderBrush="#805B8DEF" BorderThickness="1.4" Padding="30">
        <Border.Effect>
            <DropShadowEffect Color="#AA4C7DFF" BlurRadius="28" ShadowDepth="0" Opacity="0.45"/>
        </Border.Effect>
        <Grid>
            <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="*"/>
                <RowDefinition Height="Auto"/>
            </Grid.RowDefinitions>

            <!-- Header -->
            <StackPanel Grid.Row="0" Orientation="Horizontal" HorizontalAlignment="Center">
                <TextBlock Text="__SUBTITLE__" Foreground="#FFA9C3F7" FontSize="13" FontWeight="SemiBold"
                           VerticalAlignment="Center" Margin="0,0,14,0"/>
                <Border Width="1.4" Background="#40FFFFFF" VerticalAlignment="Stretch"/>
                <TextBlock Text="CLEANUP" Foreground="#FF8E9FC0" FontSize="13" FontWeight="SemiBold"
                           VerticalAlignment="Center" Margin="14,0,0,0"/>
            </StackPanel>
            <TextBlock Name="MainTitle" Grid.Row="1" Text="__TITLE__" Foreground="White" FontSize="34" FontWeight="Bold"
                       Margin="0,18,0,0" HorizontalAlignment="Center" TextWrapping="Wrap"
                       FontFamily="Segoe UI Variable Display, Segoe UI"/>
            <StackPanel Grid.Row="2" Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,14,0,0">
                <Border Width="220" Height="2" CornerRadius="1" Background="#FF4C7DFF"/>
                <TextBlock Text="__TAGLINE__" Foreground="#FF8E9FC0" FontSize="11" FontWeight="SemiBold"
                           VerticalAlignment="Center" Margin="14,0,0,0"/>
            </StackPanel>

            <!-- Checkbox columns -->
            <Grid Grid.Row="3" Margin="0,22,0,14">
                <StackPanel Name="ColAll" Orientation="Vertical" HorizontalAlignment="Stretch">
                    <ScrollViewer VerticalScrollBarVisibility="Auto" MaxHeight="560">
                        <StackPanel Name="ListRoot" Orientation="Vertical"/>
                    </ScrollViewer>
                </StackPanel>
            </Grid>

            <!-- Buttons (WrapPanel: falls to 2 rows on narrow windows) -->
            <WrapPanel Grid.Row="4" Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,4,0,0">
                <Button Name="BtnAll"  Content="__ALL__"    Padding="22,9" Margin="0,0,10,0"
                        Background="#1A2438" Foreground="#FFE8EEF7" BorderBrush="#33FFFFFF" BorderThickness="1"
                        FontSize="13" Cursor="Hand"/>
                <Button Name="BtnNone" Content="__NONE__"   Padding="22,9" Margin="0,0,10,0"
                        Background="#1A2438" Foreground="#FFE8EEF7" BorderBrush="#33FFFFFF" BorderThickness="1"
                        FontSize="13" Cursor="Hand"/>
                <Button Name="BtnScan" Content="__SCAN__"   Padding="22,9" Margin="0,0,10,0"
                        Background="#1A3824" Foreground="#FF8FE6B8" BorderBrush="#335B8DEF" BorderThickness="1"
                        FontSize="13" Cursor="Hand"/>
                <Button Name="BtnCancel" Content="__CANCEL__" Padding="22,9" Margin="0,0,10,0"
                        Background="#241A2438" Foreground="#FFC9D4E8" BorderBrush="#44FFFFFF" BorderThickness="1"
                        FontSize="13" Cursor="Hand"/>
                <Button Name="BtnGo" Content="__GO__" Padding="34,9"
                        Background="#FF4C7DFF" Foreground="White" BorderBrush="#FF7C9BFF" BorderThickness="1"
                        FontSize="14" FontWeight="SemiBold" Cursor="Hand"/>
            </WrapPanel>
        </Grid>
    </Border>
</Window>
'@

$xaml = $xaml.Replace('__TITLE__',    $L.title)
$xaml = $xaml.Replace('__SUBTITLE__', $L.subtitle)
$xaml = $xaml.Replace('__TAGLINE__',  $L.tagline)
$xaml = $xaml.Replace('__ALL__',      $L.btnAll)
$xaml = $xaml.Replace('__NONE__',     $L.btnNone)
$xaml = $xaml.Replace('__SCAN__',     $L.btnScan)
$xaml = $xaml.Replace('__CANCEL__',   $L.btnCancel)
$xaml = $xaml.Replace('__GO__',       $L.btnGo)

$reader = New-Object System.Xml.XmlNodeReader ([xml]$xaml)
$window = [Windows.Markup.XamlReader]::Load($reader)

# --- Responsive sizing (small screens / high DPI) ------------------------------
$work  = [System.Windows.SystemParameters]::WorkArea
$availW = $work.Width
$availH = $work.Height
$borderPad = 30.0
$border = $window.Content | Where-Object { $_.GetType().Name -eq 'Border' } | Select-Object -First 1
if ($border) { $borderPad = $border.Padding.Left }
$innerPad = 14.0

$fitTitle = Get-FitFontSize $L.title 'Segoe UI' 34.0 15.0 (($availW - 2*$borderPad - 2*$innerPad) * 1.0)
$window.FindName('MainTitle').FontSize = [double]$fitTitle

$minWinW = 440.0
$maxWinH = ($availH - 40.0)
$winW = [double][math]::Min(840.0, ($availW - 60.0))
if ($winW -lt $minWinW) { $winW = [math]::Min($minWinW, $availW - 40.0) }
$winH = [double][math]::Min(830.0, $maxWinH)

# List area: keep between 30% and 75% of the inner height
$innerH = $winH - (2*$borderPad) - (34.0 + 40.0 + 12.0 + 52.0)   # title + tagline + margins + buttons
$listMax = [math]::Round($innerH * 0.72); if ($listMax -lt 220.0) { $listMax = 220.0 }; if ($listMax -gt 560.0) { $listMax = 560.0 }
$colAll = $window.FindName('ColAll'); $sv = $null; if ($colAll -and $colAll.Children) { foreach ($ch in $colAll.Children) { if ($ch -is [System.Windows.Controls.ScrollViewer]) { $sv = $ch; break } } }
if ($sv) { $sv.MaxHeight = $listMax }

$window.Width  = $winW
$window.Height = $winH
$window.MaxWidth  = $availW
$window.MaxHeight = $availH
$window.SizeToContent = [System.Windows.SizeToContent]::Manual   # fixed size, content scrolls inside
$window.WindowStartupLocation = [System.Windows.WindowStartupLocation]::CenterScreen

# --- Drag to move: click anywhere (interactive controls stay clickable) ----------
$window.Add_MouseLeftButtonDown({
    param($s, $e)
    $src = $e.Source
    if ($src -is [System.Windows.Controls.Button])   { return }
    if ($src -is [System.Windows.Controls.CheckBox]) { return }
    if ($src -is [System.Windows.Controls.TextBlock]) {
        if ($src.Parent -is [System.Windows.Controls.CheckBox]) { return }
    }
    try { $s.DragMove() } catch { }
})

# --- Scan helpers (dry-run measurement, no deletion) ---------------------------
$script:scanResults = @{}
function Measure-Path([string]$Path) {
    $p = [Environment]::ExpandEnvironmentVariables($Path)
    $size = 0
    Get-ChildItem -LiteralPath $p -Recurse -Force -EA SilentlyContinue | ForEach-Object {
        $size += $_.Length
    }
    $size
}
function Measure-Glob([string]$GlobPath) {
    $size = 0
    Get-ChildItem -Path $GlobPath -Recurse -Force -EA SilentlyContinue | ForEach-Object { $size += $_.Length }
    $size
}
function Measure-All {
    # One disk list, shared by every category
    $drives = (Get-CimInstance -Namespace root/CIMV2 -ClassName Win32_LogicalDisk -Filter "DriveType=3" -EA SilentlyContinue | ForEach-Object { $_.DeviceID })
    if (-not $drives) { $drives = @($env:SystemDrive) }
    $r = [ordered]@{}

    $size = 0
    $size += (Measure-Path "%TEMP%")
    $size += (Measure-Path "%WINDIR%\Temp")
    $size += (Measure-Path "%LOCALAPPDATA%\Microsoft\Windows\INetCache")
    $size += (Measure-Path "%LOCALAPPDATA%\Microsoft\Windows\Temporary Internet Files")
    $size += (Measure-Path "%LOCALAPPDATA%\Microsoft\Windows\INetCookies")
    $size += (Measure-Path "%LOCALAPPDATA%\Microsoft\Windows\History")
    foreach ($root in $drives) {
        foreach ($u in (Get-ChildItem -LiteralPath (Join-Path $root 'Users') -Directory -EA SilentlyContinue | Where-Object { $_.Name -notin @('Public','Default','All Users') })) {
            $size += (Measure-Path (Join-Path $u.FullName 'AppData\Local\Temp'))
        }
    }
    $r['temp'] = $size

    $size = 0
    $size += (Measure-Glob "$env:SystemRoot\Logs\CBS\*.log")
    $size += (Measure-Glob "$env:SystemRoot\Logs\DISM\*.log")
    $size += (Measure-Glob "$env:SystemRoot\Logs\SCEFFault\*.log")
    $size += (Measure-Glob "$env:SystemRoot\Logs\WindowsUpdate\*.log")
    $r['logs'] = $size

    $size = 0
    foreach ($root in $drives) {
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Local\Google\Chrome\User Data\*\Cache'))
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Local\Google\Chrome\User Data\*\Code Cache'))
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Local\Google\Chrome\User Data\*\GPUCache'))
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Local\Microsoft\Edge\User Data\*\Cache'))
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Local\Microsoft\Edge\User Data\*\Code Cache'))
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Local\Microsoft\Edge\User Data\*\GPUCache'))
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Local\BraveSoftware\Brave-Browser\User Data\*\Cache'))
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Local\BraveSoftware\Brave-Browser\User Data\*\Code Cache'))
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Local\BraveSoftware\Brave-Browser\User Data\*\GPUCache'))
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Local\Mozilla\Firefox\Profiles\*\cache2'))
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Local\Mozilla\Firefox\Profiles\*\startupCache'))
		$size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Local\zen\Profiles\*\cache2'))
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Local\zen\Profiles\*\startupCache'))
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Roaming\com.opera.Opera\*\Cache'))
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Local\Vivaldo\User Data\*\Cache'))
    }
    $r['browsers'] = $size

    $size = 0
    foreach ($root in $drives) {
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Local\Microsoft\Windows\Explorer\thumbcache_*.db'))
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Local\Microsoft\Windows\Explorer\iconcache_*.db'))
    }
    $r['thumbs'] = $size

    $size = 0
    foreach ($root in $drives) { $size += (Measure-Path (Join-Path $root '$Recycle.Bin')) }
    $r['recycle'] = $size

    $size = 0
    $size += (Measure-Path "%LOCALAPPDATA%\Microsoft\Windows\Recent")
    $r['mru'] = $size

    $size = 0
    $size += (Measure-Path "$env:SystemRoot\SoftwareDistribution\Download")
    $size += (Measure-Path "$env:SystemRoot\SoftwareDistribution\NetworkDownloadTemp")
    $size += (Measure-Path "%PROGRAMDATA%\Microsoft\Windows Defender\Scans\History")
    $r['wu'] = $size

    $size = 0
    foreach ($root in $drives) {
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Local\npm-cache'))
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Local\pip\Cache'))
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Local\Yarn\Cache'))
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Roaming\Code\CachedData'))
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Roaming\Code\CachedExtensions'))
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Local\NuGet\v3-cache'))
        $size += (Measure-Glob (Join-Path $root 'Users\*\.gradle\caches'))
    }
    $r['dev'] = $size

    $size = 0
    foreach ($root in $drives) {
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Roaming\Microsoft\Teams\Cache'))
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Local\Microsoft\Teams\*\Cache'))
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Local\discord\Cache'))
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Local\Slack\Cache'))
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Local\Spotify\Storage'))
    }
    $r['msg'] = $size

    $size = 0
    foreach ($root in $drives) {
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Local\D3DSCache'))
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Local\NVIDIA\DXCache'))
        $size += (Measure-Glob (Join-Path $root 'Users\*\AppData\Local\NVIDIA\GLCache'))
    }
    $r['shaders'] = $size

    $size = 0
    foreach ($root in $drives) {
        $size += (Measure-Path (Join-Path $root 'Users\*\AppData\Local\CrashDumps'))
        $size += (Measure-Path (Join-Path $root 'Users\*\AppData\Local\Microsoft\Windows\WER'))
    }
    $size += (Measure-Path "%PROGRAMDATA%\Microsoft\Windows\WER\ReportQueue")
    $size += (Measure-Path "%PROGRAMDATA%\Microsoft\Windows\WER\ReportArchive")
    $r['wer'] = $size

    # Cleanmgr-style: shared stores already counted above (no double count)
    $r['cleanmgr'] = 0

    $size = 0
    $size += (Measure-Path "$env:SystemRoot\Prefetch")
    $r['prefetch'] = $size

    $size = 0
    foreach ($root in $drives) {
        $size += (Measure-Path (Join-Path $root 'Temp'))
        $size += (Measure-Path (Join-Path $root 'tmp'))
        foreach ($f in (Get-ChildItem -LiteralPath $root -Directory -Filter 'FOUND.*' -EA SilentlyContinue)) {
            $size += (Measure-Path $f.FullName)
        }
    }
    $r['disks'] = $size

    $size = 0
    $size += (Measure-Path "$env:SystemDrive\Windows.old")
    $size += (Measure-Path "$env:SystemDrive\`$Windows.~BT")
    $size += (Measure-Path "$env:SystemDrive\`$Windows.~WS")
    $r['dangerous'] = $size

    $size = 0
    $size += (Measure-Path "$env:SystemDrive\Restore")
    $r['rp'] = $size

    # SFC/DISM component store: static estimate (cannot be measured directly)
    $r['sfc'] = 1073741824

    [pscustomobject]@{
        Total      = ($r.Values | Measure-Object -Sum).Sum
        ByCategory = $r
    }
}

# --- Wire the scan button ------------------------------------------------------
$labelMap = @{}
foreach ($it in $L.items) { $labelMap[$it.k] = if ($isFrench) { $it.fr } else { $it.en } }

$btnScan = $window.FindName('BtnScan')
$btnScan.IsEnabled = $true
$btnScan.Add_Click([System.Windows.RoutedEventHandler]{
    $checked = @{}
    foreach ($kv in $boxes.GetEnumerator()) { if ($kv.Value.IsChecked) { $checked[$kv.Key] = $true } }
    $btnAll2    = $window.FindName('BtnAll')
    $btnNone2   = $window.FindName('BtnNone')
    $btnCancel2 = $window.FindName('BtnCancel')
    $btnGo2     = $window.FindName('BtnGo')
    $btnAll2.IsEnabled = $false; $btnNone2.IsEnabled = $false
    $btnCancel2.IsEnabled = $false; $btnGo2.IsEnabled = $false
    $btnScan.IsEnabled = $false
    $btnScan.Content = $L.scanBusy

    # The job runs in a child process: it cannot see the script's functions.
    # Embed the full function bodies directly in the job script.
    $scanJob = Start-Job {
        $ErrorActionPreference = 'SilentlyContinue'

        # NOTE: named MPATH/MGLOB (not MP/MG) so they don't clash with
        # PowerShell's built-in constant aliases (MPATH = Move-ItemProperty).
        function MPATH([string]$Path) {
            $p = [Environment]::ExpandEnvironmentVariables($Path)
            $size = 0
            Get-ChildItem -LiteralPath $p -Recurse -Force -EA SilentlyContinue | ForEach-Object { $size += $_.Length }
            $size
        }
        function MGLOB([string]$GlobPath) {
            $size = 0
            Get-ChildItem -Path $GlobPath -Recurse -Force -EA SilentlyContinue | ForEach-Object { $size += $_.Length }
            $size
        }

        # One disk list, shared by every category
        $drives = (Get-CimInstance -Namespace root/CIMV2 -ClassName Win32_LogicalDisk -Filter "DriveType=3" -EA SilentlyContinue | ForEach-Object { $_.DeviceID })
        if (-not $drives) { $drives = @($env:SystemDrive) }
        $r = [ordered]@{}

        $size = 0
        $size += (MPATH "%TEMP%")
        $size += (MPATH "%WINDIR%\Temp")
        $size += (MPATH "%LOCALAPPDATA%\Microsoft\Windows\INetCache")
        $size += (MPATH "%LOCALAPPDATA%\Microsoft\Windows\Temporary Internet Files")
        $size += (MPATH "%LOCALAPPDATA%\Microsoft\Windows\INetCookies")
        $size += (MPATH "%LOCALAPPDATA%\Microsoft\Windows\History")
        foreach ($root in $drives) {
            foreach ($u in (Get-ChildItem -LiteralPath (Join-Path $root 'Users') -Directory -EA SilentlyContinue | Where-Object { $_.Name -notin @('Public','Default','All Users') })) {
                $size += (MPATH (Join-Path $u.FullName 'AppData\Local\Temp'))
            }
        }
        $r['temp'] = $size

        $size = 0
        $size += (MGLOB "$env:SystemRoot\Logs\CBS\*.log")
        $size += (MGLOB "$env:SystemRoot\Logs\DISM\*.log")
        $size += (MGLOB "$env:SystemRoot\Logs\SCEFFault\*.log")
        $size += (MGLOB "$env:SystemRoot\Logs\WindowsUpdate\*.log")
        $r['logs'] = $size

        $size = 0
        foreach ($root in $drives) {
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Local\Google\Chrome\User Data\*\Cache'))
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Local\Google\Chrome\User Data\*\Code Cache'))
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Local\Google\Chrome\User Data\*\GPUCache'))
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Local\Microsoft\Edge\User Data\*\Cache'))
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Local\Microsoft\Edge\User Data\*\Code Cache'))
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Local\Microsoft\Edge\User Data\*\GPUCache'))
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Local\BraveSoftware\Brave-Browser\User Data\*\Cache'))
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Local\BraveSoftware\Brave-Browser\User Data\*\Code Cache'))
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Local\BraveSoftware\Brave-Browser\User Data\*\GPUCache'))
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Local\Mozilla\Firefox\Profiles\*\cache2'))
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Local\Mozilla\Firefox\Profiles\*\startupCache'))
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Roaming\com.opera.Opera\*\Cache'))
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Local\Vivaldo\User Data\*\Cache'))
        }
        $r['browsers'] = $size

        $size = 0
        foreach ($root in $drives) {
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Local\Microsoft\Windows\Explorer\thumbcache_*.db'))
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Local\Microsoft\Windows\Explorer\iconcache_*.db'))
        }
        $r['thumbs'] = $size

        $size = 0
        foreach ($root in $drives) { $size += (MPATH (Join-Path $root '$Recycle.Bin')) }
        $r['recycle'] = $size

        $size = 0
        $size += (MPATH "%LOCALAPPDATA%\Microsoft\Windows\Recent")
        $r['mru'] = $size

        $size = 0
        $size += (MPATH "$env:SystemRoot\SoftwareDistribution\Download")
        $size += (MPATH "$env:SystemRoot\SoftwareDistribution\NetworkDownloadTemp")
        $size += (MPATH "%PROGRAMDATA%\Microsoft\Windows Defender\Scans\History")
        $r['wu'] = $size

        $size = 0
        foreach ($root in $drives) {
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Local\npm-cache'))
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Local\pip\Cache'))
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Local\Yarn\Cache'))
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Roaming\Code\CachedData'))
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Roaming\Code\CachedExtensions'))
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Local\NuGet\v3-cache'))
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Local\.gradle\caches'))
        }
        $r['dev'] = $size

        $size = 0
        foreach ($root in $drives) {
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Roaming\Microsoft\Teams\Cache'))
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Local\Microsoft\Teams\*\Cache'))
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Local\discord\Cache'))
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Local\Slack\Cache'))
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Local\Spotify\Storage'))
        }
        $r['msg'] = $size

        $size = 0
        foreach ($root in $drives) {
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Local\D3DSCache'))
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Local\NVIDIA\DXCache'))
            $size += (MGLOB (Join-Path $root 'Users\*\AppData\Local\NVIDIA\GLCache'))
        }
        $r['shaders'] = $size

        $size = 0
        foreach ($root in $drives) {
            $size += (MPATH (Join-Path $root 'Users\*\AppData\Local\CrashDumps'))
            $size += (MPATH (Join-Path $root 'Users\*\AppData\Local\Microsoft\Windows\WER'))
        }
        $size += (MPATH "%PROGRAMDATA%\Microsoft\Windows\WER\ReportQueue")
        $size += (MPATH "%PROGRAMDATA%\Microsoft\Windows\WER\ReportArchive")
        $r['wer'] = $size

        # Cleanmgr-style: shared stores already counted above (no double count)
        $r['cleanmgr'] = 0

        $size = 0
        $size += (MPATH "$env:SystemRoot\Prefetch")
        $r['prefetch'] = $size

        $size = 0
        foreach ($root in $drives) {
            $size += (MPATH (Join-Path $root 'Temp'))
            $size += (MPATH (Join-Path $root 'tmp'))
            foreach ($f in (Get-ChildItem -LiteralPath $root -Directory -Filter 'FOUND.*' -EA SilentlyContinue)) {
                $size += (MPATH $f.FullName)
            }
        }
        $r['disks'] = $size

        $size = 0
        $size += (MPATH "$env:SystemDrive\Windows.old")
        $size += (MPATH "$env:SystemDrive\`$Windows.~BT")
        $size += (MPATH "$env:SystemDrive\`$Windows.~WS")
        $r['dangerous'] = $size

        $size = 0
        $size += (MPATH "$env:SystemDrive\Restore")
        $r['rp'] = $size

        # SFC/DISM component store: static estimate (cannot be measured directly)
        $r['sfc'] = 1073741824

        [pscustomobject]@{
            Total      = ($r.Values | Measure-Object -Sum).Sum
            ByCategory = $r
        }
    }
    $deadline = (Get-Date).AddSeconds(120)
    while ($scanJob.State -ne [System.Management.Automation.JobState]::Completed -and
          $scanJob.State -ne [System.Management.Automation.JobState]::Failed -and
          (Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 80
    }
    $finished = ($scanJob.State -eq [System.Management.Automation.JobState]::Completed)
    if ($finished) {
        $res = Receive-Job $scanJob
        if ($res -is [System.Collections.IList]) { $res = $res | Select-Object -First 1 }
        if (-not $res) {
            [System.Windows.MessageBox]::Show($L.scanTo, $L.scanTitle, $L.btnOk, 'Warning')
        } else {
            $rows = @()
            foreach ($k in $res.ByCategory.Keys) {
                if (-not $checked.ContainsKey($k)) { continue }
                $size = [long]$res.ByCategory[$k]
                if ($size -le 0) { continue }
                $lbl = $labelMap[$k]
                if (-not $lbl) { continue }
                $rows += [pscustomobject]@{ Label = $lbl; Size = $size }
            }
            $rows = $rows | Sort-Object Size -Descending
            $total = ($rows | Measure-Object Size -Sum).Sum
            $totalGB = [math]::Round($total / 1GB, 2)
            $msg = $L.scanOk -f $totalGB
            if ($rows.Count -gt 0) {
                $msg += "`n`n" + $L.scanDet
                foreach ($r in $rows) {
                    $sz = $r.Size
                    if ($sz -ge 1GB)      { $szTxt = ('{0:N1}' -f ($sz / 1GB)) + ' GB' }
                    elseif ($sz -ge 1MB)  { $szTxt = ('{0:N0}' -f ($sz / 1MB)) + ' MB' }
                    elseif ($sz -ge 1KB)  { $szTxt = ('{0:N0}' -f ($sz / 1KB)) + ' KB' }
                    else                  { $szTxt = ('{0:N0} B' -f $sz) }
                    $msg += "`n   -  " + $r.Label
                    $msg += "`n      " + $szTxt
                }
            }
            [System.Windows.MessageBox]::Show($msg, $L.scanTitle, $L.btnOk, 'Information')
        }
    } else {
        [System.Windows.MessageBox]::Show($L.scanTo, $L.scanTitle, $L.btnOk, 'Warning')
    }
    $btnScan.IsEnabled = $true
    $btnScan.Content = $L.btnScan
    $btnAll2.IsEnabled = $true; $btnNone2.IsEnabled = $true
    $btnCancel2.IsEnabled = $true; $btnGo2.IsEnabled = $true
})


# --- Build checkboxes: one full-width column, 3 clearly separated groups --------
$boxes = @{}
$root  = $window.FindName('ListRoot')
$groupColors = @{
    0 = [byte[]]@(0xA9, 0xC3, 0xF7)   # BASE  - blue
    1 = [byte[]]@(0x8F, 0xE6, 0xB8)   # EXTRAS - green
    2 = [byte[]]@(0xF0, 0xC9, 0x9A)   # A RISK - amber
}
$lastG = $null
foreach ($it in $L.items) {
    if ($it.g -ne $lastG) {
        if ($null -ne $lastG) {
            $line = New-Object System.Windows.Shapes.Rectangle
            $line.Height = 1
            $line.Fill   = New-Object System.Windows.Media.SolidColorBrush([System.Windows.Media.Color]::FromRgb([byte]0x2A, [byte]0x3A, [byte]0x55))
            $line.Margin = New-Object System.Windows.Thickness(0, 11, 0, 9)
            $root.Children.Add($line)
        }
        $hdr = New-Object System.Windows.Controls.TextBlock
        $hdr.Text = $grpName[$it.g]
        $hdr.Foreground = New-Object System.Windows.Media.SolidColorBrush(
            [System.Windows.Media.Color]::FromRgb($groupColors[$it.g][0], $groupColors[$it.g][1], $groupColors[$it.g][2]))
        $hdr.FontSize = 12; $hdr.FontWeight = [System.Windows.FontWeights]::Bold
        $hdr.Margin = New-Object System.Windows.Thickness(0, 0, 0, 6)
        $root.Children.Add($hdr)
        $lastG = $it.g
    }
    $cb = New-Object System.Windows.Controls.CheckBox
    # Wrap long labels instead of clipping them on narrow windows
    $lbl = New-Object System.Windows.Controls.TextBlock
    $lbl.Text = if ($isFrench) { $it.fr } else { $it.en }
    $lbl.TextWrapping = [System.Windows.TextWrapping]::Wrap
    $lbl.FontSize = 12.5
    $lbl.Foreground = New-Object System.Windows.Media.SolidColorBrush([System.Windows.Media.Color]::FromRgb([byte]0xE8, [byte]0xEE, [byte]0xF7))
    $lbl.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    $cb.Content = $lbl
    $cb.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Stretch
    $cb.Foreground = New-Object System.Windows.Media.SolidColorBrush([System.Windows.Media.Color]::FromRgb([byte]0xE8, [byte]0xEE, [byte]0xF7))
    $cb.FontSize = 12.5
    $cb.Margin = New-Object System.Windows.Thickness(0, 2, 0, 2)
    $cb.IsChecked = ($it.g -eq 0)   # BASE pre-checked
    $boxes[$it.k] = $cb
    $root.Children.Add($cb)
}

# --- Buttons ------------------------------------------------------------------
$btnAll    = $window.FindName('BtnAll')
$btnNone   = $window.FindName('BtnNone')
$btnCancel = $window.FindName('BtnCancel')
$btnGo     = $window.FindName('BtnGo')
$script:selected = $null

$btnAll.Add_Click([System.Windows.RoutedEventHandler]{
    foreach ($b in $boxes.Values) { $b.IsChecked = $true }
})
$btnNone.Add_Click([System.Windows.RoutedEventHandler]{
    foreach ($b in $boxes.Values) { $b.IsChecked = $false }
})
$btnCancel.Add_Click([System.Windows.RoutedEventHandler]{
    $script:selected = @{}
    $window.Close()
})
$btnGo.Add_Click([System.Windows.RoutedEventHandler]{
    $script:selected = @{}
    foreach ($kv in $boxes.GetEnumerator()) {
        if ($kv.Value.IsChecked) { $script:selected[$kv.Key] = $true }
    }
    $window.Close()
})
$window.Add_Closing([System.ComponentModel.CancelEventHandler]{
    if ($null -eq $script:selected) { $script:selected = @{} }
})

$window.ShowDialog() | Out-Null
}
else {
    # -All : no selection window, BASE + EXTRAS (RISKY only with -IncludeRisky)
    $script:selected = @{}
    foreach ($it in $L.items) {
        if ($it.g -lt 2 -or $IncludeRisky) { $script:selected[$it.k] = $true }
    }
    Write-Host ''
    Write-Host ('   Mode -All : ' + $script:selected.Count + ' categories selected (no window)') -ForegroundColor DarkGray
}
$sel = $script:selected

# =============================================================================
#  PIPELINE  (runs the checked items, in order)
# =============================================================================
Banner ('LexBoosT - Ultimate Disk Cleanup')

# ---------- temp / logs / recycle / mru / wu / cleanmgr / prefetch ----------
if ($sel['temp']) {
    Banner '1. Temporary files (system + profiles)'
    Clear-Folder '%TEMP%'
    # System + other profiles: files older than 24 h only (running installers,
    # DISM and Windows Update work in these folders)
    Clear-Folder '%WINDIR%\Temp' 24
    Get-ChildItem -LiteralPath "$env:SystemDrive\Users" -Directory -EA SilentlyContinue |
        Where-Object { $_.Name -notin @('Public', 'Default', 'All Users') } |
        ForEach-Object { Clear-Folder (Join-Path $_.FullName 'AppData\Local\Temp') 24 }
    @(
      '%LOCALAPPDATA%\Microsoft\Windows\INetCache',
      '%LOCALAPPDATA%\Microsoft\Windows\Temporary Internet Files',
      '%LOCALAPPDATA%\Microsoft\Windows\INetCookies',
      '%LOCALAPPDATA%\Microsoft\Windows\History'
    ) | ForEach-Object { Clear-Folder $_ }
    Ok 'temporary / web-cache folders cleared'
}

if ($sel['logs']) {
    Banner '2. System logs'
    # catroot2 (catalog database) is never touched: it is not a log.
    @(
      '%SYSTEMROOT%\comsetup.log',
      '%SYSTEMROOT%\DtcInstall.log',
      '%SYSTEMROOT%\PFRO.log',
      '%SYSTEMROOT%\setupact.log',
      '%SYSTEMROOT%\setuperr.log',
      '%SYSTEMROOT%\setupapi.log',
      '%SYSTEMROOT%\inf\setupapi.dev.log',
      '%SYSTEMROOT%\Logs\CBS\CbsPersist_*.log',
      '%SYSTEMROOT%\Logs\CBS\CbsPersist_*.cab',
      '%SYSTEMROOT%\Logs\DISM\*.log',
      '%SYSTEMROOT%\Logs\PIR\*.txt',
      '%SYSTEMROOT%\Logs\spupgrade\spwow64.log',
      '%SYSTEMROOT%\Logs\spupgrade\errorsp.txt',
      '%SYSTEMROOT%\Logs\spupgrade\update.log',
      '%SYSTEMROOT%\Logs\SCEFFault\*.log',
      '%SYSTEMROOT%\Logs\WindowsUpdate\*.log',
      '%SYSTEMROOT%\System32\drivers\wdi\LogFiles\*.log',
      '%SYSTEMROOT%\System32\wbem\Providers\*.log',
      '%SYSTEMROOT%\System32\LogFiles\W3SVC\**\*.log'
    ) | ForEach-Object { Clear-File $_ }
    Ok 'log files removed (active CBS.log kept)'
    # Event logs (Event Viewer) - security-relevant channels are kept
    $keepLogs = @('Microsoft-Windows-LiveId/Operational', 'System/ExtendedEvents', 'System/CodeIntegrity',
                  'Security/Operational', 'Microsoft-Windows-DNS-Client/Debug')
    $evt = @(wevtutil el | Where-Object { $_ -and ($keepLogs -notcontains $_) })
    if ($evt.Count -gt 0) {
        foreach ($line in $evt) { wevtutil cl "$line" *> $null }
        Ok 'event log stores cleared'
    } else { Skip 'event log enumeration empty' }
}

if ($sel['browsers']) {
    Banner '3. Browser caches (all profiles)'
    Stop-Process -Name chrome, msedge, firefox, opera, browser, brave -Force -EA SilentlyContinue
    $profiles = @(Get-ChildItem -LiteralPath "$env:SystemDrive\Users" -Directory -EA SilentlyContinue |
                  Where-Object { $_.Name -notin @('Public', 'Default', 'All Users') })
    foreach ($p in $profiles) {
        $u = $p.FullName
        Write-Host ('   -- profile : ' + $p.Name) -ForegroundColor DarkGray
        # chromium family (per browser, per profile dir)
        Clear-ChromiumUserData "$u\AppData\Local\Google\Chrome\User Data"
        Clear-ChromiumUserData "$u\AppData\Local\Microsoft\Edge\User Data"
        Clear-ChromiumUserData "$u\AppData\Local\BraveSoftware\Brave-Browser\User Data"
        Clear-ChromiumUserData "$u\AppData\Local\Yandex\YandexBrowser\User Data"
        Clear-ChromiumUserData "$u\AppData\Roaming\Opera Software\Opera Stable"
        # firefox (per profile)
        Get-ChildItem -LiteralPath "$u\AppData\Local\Mozilla\Firefox\Profiles" -Directory -EA SilentlyContinue | ForEach-Object {
            Clear-Folder (Join-Path $_.FullName 'cache2')
            Clear-Folder (Join-Path $_.FullName 'startupCache')
        }
    }
    Ok ('browser caches wiped (' + $profiles.Count + ' profile(s))')
}

if ($sel['thumbs']) {
    Banner '4. Thumbnail / icon cache'
    # Only the cache databases: the rest of the Explorer folder is kept
    Get-ChildItem -LiteralPath "$env:SystemDrive\Users" -Directory -EA SilentlyContinue | Where-Object {
        $_.Name -notin @('Public', 'Default', 'All Users')
    } | ForEach-Object {
        Get-ChildItem -LiteralPath "$($_.FullName)\AppData\Local\Microsoft\Windows\Explorer" -Filter 'thumbcache_*.db' -File -Force -EA SilentlyContinue | ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force -EA SilentlyContinue }
        Get-ChildItem -LiteralPath "$($_.FullName)\AppData\Local\Microsoft\Windows\Explorer" -Filter 'iconcache_*.db' -File -Force -EA SilentlyContinue | ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force -EA SilentlyContinue }
    }
    Ok 'thumbnail / icon cache cleared (auto-rebuilds on next use)'
}

if ($sel['recycle']) {
    Banner '5. Recycle Bin'
    try {
        Clear-RecycleBin -Force -EA Stop
    } catch {
        foreach ($drv in (Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -EA SilentlyContinue)) {
            Get-ChildItem -LiteralPath (Join-Path $drv.DeviceID '$Recycle.Bin') -Directory -Force -EA SilentlyContinue |
                ForEach-Object { Clear-Folder $_.FullName }
        }
    }
    Ok 'recycle bin emptied (all local disks)'
}

if ($sel['mru']) {
    Banner '6. Recent files history (registry)'
    Clear-File '%APPDATA%\Microsoft\Windows\Recent\*.lnk'
    @(
      '%APPDATA%\Microsoft\Windows\Recent\AutomaticDestinations',
      '%APPDATA%\Microsoft\Windows\Recent\CustomDestinations'
    ) | ForEach-Object { Clear-Folder $_ }
    Remove-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StreamMRU' -Name 'MRUList', 'MRUListEx' -EA SilentlyContinue
    $runKey  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\RunMRU'
    $runItem = Get-Item -Path $runKey -EA SilentlyContinue
    if ($runItem) {
        foreach ($n in @($runItem.Property)) { Remove-ItemProperty -Path $runKey -Name $n -EA SilentlyContinue }
    }
    Ok 'recent files + run history cleared'
}

if ($sel['wu']) {
    Banner '7. Windows Update cache + Defender history'
    $busy = Get-ServicingBusyReason
    if ($busy) {
        Skip ('Windows Update cache kept: ' + $busy + ' - reboot, then run again')
    } else {
        # Download cache only. DataStore (update database), catroot2 and the
        # servicing stack are never touched; TrustedInstaller is never stopped.
        $wuSvcs = @('wuauserv', 'bits')
        $wasRunning = @($wuSvcs | Where-Object { (Get-Service -Name $_ -EA SilentlyContinue).Status -eq 'Running' })
        foreach ($svc in $wuSvcs) { Stop-Service -Name $svc -Force -EA SilentlyContinue }
        foreach ($svc in $wuSvcs) {
            try { (Get-Service -Name $svc -EA Stop).WaitForStatus('Stopped', [TimeSpan]::FromSeconds(30)) } catch {}
        }
        Clear-Folder '%SYSTEMROOT%\SoftwareDistribution\Download'
        Clear-Folder '%SYSTEMROOT%\SoftwareDistribution\NetworkDownloadTemp'
        foreach ($svc in $wasRunning) { Start-Service -Name $svc -EA SilentlyContinue }
        Ok 'Windows Update download cache cleared'
    }
    # Defender: scan history only (definitions and engine data untouched)
    Clear-Folder '%PROGRAMDATA%\Microsoft\Windows Defender\Scans\History'
    Ok 'Defender scan history cleared'
}

if ($sel['dev']) {
    Banner '8. Developer caches'
    $profiles = @(Get-ChildItem -LiteralPath "$env:SystemDrive\Users" -Directory -EA SilentlyContinue |
                  Where-Object { $_.Name -notin @('Public', 'Default', 'All Users') })
    foreach ($p in $profiles) {
        $u = $p.FullName
        Write-Host ('   -- profile : ' + $p.Name) -ForegroundColor DarkGray
        @(
          "$u\AppData\Local\npm-cache",
          "$u\AppData\Local\pip\Cache",
          "$u\AppData\Local\Yarn\Cache",
          "$u\AppData\Local\NuGet\v3-cache",
          "$u\AppData\Roaming\Code\Cache",
          "$u\AppData\Roaming\Code\CachedData",
          "$u\.gradle\caches"
        ) | ForEach-Object { Clear-Folder $_ }
    }
    Ok ('dev caches wiped (' + $profiles.Count + ' profile(s))')
}

if ($sel['msg']) {
    Banner '9. Messenger / media caches'
    $profiles = @(Get-ChildItem -LiteralPath "$env:SystemDrive\Users" -Directory -EA SilentlyContinue |
                  Where-Object { $_.Name -notin @('Public', 'Default', 'All Users') })
    foreach ($p in $profiles) {
        $u = $p.FullName
        @(
          "$u\AppData\Roaming\Microsoft\Teams\Cache",
          "$u\AppData\Roaming\Microsoft\Teams\GPUCache",
          "$u\AppData\Local\discord\Cache",
          "$u\AppData\Local\discord\GPUCache",
          "$u\AppData\Local\slack\Cache",
          "$u\AppData\Local\Slack\Cache",
          "$u\AppData\Local\Spotify\Storage"
        ) | ForEach-Object { Clear-Folder $_ }
    }
    Ok 'messenger / media caches wiped'
}

if ($sel['shaders']) {
    Banner '10. Shader caches (D3D / NVIDIA)'
    $profiles = @(Get-ChildItem -LiteralPath "$env:SystemDrive\Users" -Directory -EA SilentlyContinue |
                  Where-Object { $_.Name -notin @('Public', 'Default', 'All Users') })
    foreach ($p in $profiles) {
        $u = $p.FullName
        @(
          "$u\AppData\Local\D3DSCache",
          "$u\AppData\Local\NVIDIA\DXCache",
          "$u\AppData\Local\NVIDIA\GLCache"
        ) | ForEach-Object { Clear-Folder $_ }
    }
    Ok 'shader caches cleared (will rebuild on first game/app launch)'
}

if ($sel['wer']) {
    Banner '11. Error reports (WER + crash dumps)'
    @(
      '%PROGRAMDATA%\Microsoft\Windows\WER\ReportQueue',
      '%PROGRAMDATA%\Microsoft\Windows\WER\ReportArchive'
    ) | ForEach-Object { Clear-Folder $_ }
    $profiles = @(Get-ChildItem -LiteralPath "$env:SystemDrive\Users" -Directory -EA SilentlyContinue |
                  Where-Object { $_.Name -notin @('Public', 'Default', 'All Users') })
    foreach ($p in $profiles) {
        $u = $p.FullName
        Clear-Folder "$u\AppData\Local\CrashDumps"
        Clear-Folder "$u\AppData\Local\Microsoft\Windows\WER"
    }
    Ok 'WER queues + crash dumps cleared'
}

if ($sel['cleanmgr']) {
    Banner '12. Disk Cleanup (cleanmgr - volume cache)'
    # Profile 1337 = safe handlers only. Never selected: Update Cleanup,
    # Temporary Setup Files, Previous Installations, Language Pack, Device Driver
    # Packages (servicing store, upgrade rollback, languages, driver store).
    $vc = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\VolumeCaches'
    $safeHandlers = @('Active Setup Temp Folders', 'BranchCache', 'D3D Shader Cache', 'Delivery Optimization Files',
                      'Diagnostic Data Viewer database files', 'Downloaded Program Files', 'Feedback Hub Archive log files',
                      'Internet Cache Files', 'Old ChkDsk Files', 'RetailDemo Offline Content', 'Setup Log Files',
                      'System error memory dump files', 'System error minidump files', 'Temporary Files',
                      'Thumbnail Cache', 'Windows Error Reporting Files')
    Get-ChildItem -Path $vc -EA SilentlyContinue | ForEach-Object {
        if ($safeHandlers -contains $_.PSChildName) {
            Set-ItemProperty -Path $_.PSPath -Name 'StateFlags1337' -Value 2 -Type DWord -EA SilentlyContinue
        } else {
            Remove-ItemProperty -Path $_.PSPath -Name 'StateFlags1337' -EA SilentlyContinue
        }
    }
    try {
        $cm = Start-Process -FilePath "$env:SystemRoot\System32\cleanmgr.exe" -ArgumentList '/sagerun:1337' -WindowStyle Hidden -PassThru
        if ($cm.WaitForExit(900000)) { Ok 'Disk Cleanup finished (safe handlers only)' }
        else { Skip 'Disk Cleanup still running in background (15 min timeout)' }
    } catch { Fail ('cleanmgr : ' + $_.Exception.Message) }
}

if ($sel['prefetch']) {
    Banner '13. Prefetch (slower next boot)'
    Clear-Folder '%SYSTEMROOT%\Prefetch'
    Ok 'prefetch cleared (Windows will rebuild it, next boot a bit slower)'
}

if ($sel['disks']) {
    Banner '14. Drive-level junk (all local disks)'
    foreach ($drv in (Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -EA SilentlyContinue)) {
        $root = $drv.DeviceID
        Clear-Folder "$root\Temp"
        Clear-Folder "$root\tmp"
        Get-ChildItem -LiteralPath "$root\" -Directory -Force -Filter 'FOUND.*' -EA SilentlyContinue | ForEach-Object { Remove-Folder $_.FullName }
    }
    Ok 'drive-level junk checked on all local disks'
}

if ($sel['dangerous']) {
    Banner '15. DANGEROUS : Windows.old + upgrade leftovers'
    # Installer\$PatchCache$ is kept: without it MSI patches (Office, VC++...)
    # can no longer be repaired or uninstalled.
    $targets = @('%SystemDrive%\Windows.old')
    # $WINDOWS.~BT / ~WS hold an upgrade that may still be in progress (feature
    # update, Insider build): removed only when Windows is installing nothing.
    $busy = Get-ServicingBusyReason
    if ($busy) { Skip ('$WINDOWS.~BT / $WINDOWS.~WS kept: ' + $busy) }
    else       { $targets += @('%SystemDrive%\$Windows.~BT', '%SystemDrive%\$Windows.~WS') }
    # takeown /D expects the localized "yes" letter
    $yes = switch ((Get-UICulture).TwoLetterISOLanguageName) { 'fr' { 'O' } 'de' { 'J' } 'nl' { 'J' } 'es' { 'S' } 'it' { 'S' } 'pt' { 'S' } default { 'Y' } }
    foreach ($d in $targets) {
        $exp = [Environment]::ExpandEnvironmentVariables($d)
        if (Test-Path -LiteralPath $exp) {
            takeown /f "$exp" /r /d $yes *> $null
            icacls "$exp" /grant *S-1-5-32-544:F /T /C /Q *> $null
            Remove-Folder $exp
            if (Test-Path -LiteralPath $exp) { Fail ('kept (locked, retry after reboot) : ' + $exp) } else { Ok ('removed (dangerous) : ' + $exp) }
        }
    }
    Ok 'dangerous tier processed'
}

if ($sel['sfc']) {
    Banner '16. Windows repair (DISM + SFC, slow)'
    # Stream progress: a percentage line renders a bar, other lines are echoed.
    function Invoke-ProcessProgress {
        param([string]$Exe, [string[]]$Args_)
        $psi = New-Object System.Diagnostics.ProcessStartInfo($Exe)
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.Arguments = ($Args_ -join ' ')
        $proc = [System.Diagnostics.Process]::Start($psi)
        $ms = New-Object System.IO.MemoryStream
        $proc.StandardOutput.BaseStream.CopyTo($ms)
        $bytes = $ms.ToArray()

        # Auto-detect output encoding:
        #   SFC writes UTF-16LE  -> null bytes at odd offsets
        #   DISM writes in the console OEM codepage (850 in French)
        $isUtf16 = ($bytes.Count -ge 4 -and (($bytes[1] -eq 0) -or ($bytes[3] -eq 0)))
        if ($isUtf16) {
            $text = [System.Text.Encoding]::Unicode.GetString($bytes)
        } else {
            try {
                $oem  = [System.Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage
                $text = [System.Text.Encoding]::GetEncoding($oem).GetString($bytes)
            } catch {
                $text = [System.Text.Encoding]::GetEncoding(850).GetString($bytes)
            }
        }

        foreach ($line in ($text -split "`r`n|`r|`n")) {
            if ([string]::IsNullOrWhiteSpace($line)) { continue }
            if ($line -match '(\d+(?:[\.,]\d+)?)\s*%') {
                $pct = [int][double]::Parse($matches[1].Replace(',', '.'), [System.Globalization.CultureInfo]::InvariantCulture)
                $w = [math]::Floor(($pct / 100) * 30)
                $bar = ('#' * $w).PadRight(30, '-')
                Write-Host ("   [{0}] {1,3}% {2}" -f $bar, $pct, $Exe) -ForegroundColor Cyan
            } else {
                Write-Host ("   | {0}" -f $line.Trim()) -ForegroundColor DarkGray
            }
        }
        $proc.WaitForExit()
        return $proc.ExitCode
    }

    $busy = Get-ServicingBusyReason
    if ($busy) {
        Skip ('Windows repair skipped: ' + $busy + ' - reboot, then run again')
    } else {
        Step 'DISM /Cleanup-Image /RestoreHealth'
        $rcDism = Invoke-ProcessProgress -Exe "$env:SystemRoot\System32\Dism.exe" -Args_ @('/Online', '/Cleanup-Image', '/RestoreHealth')
        if ($rcDism -eq 0 -or $rcDism -eq 3010) { Ok 'component store healthy' }
        else { Fail ('DISM RestoreHealth failed (exit ' + $rcDism + ') - run Repair_Windows_Update.bat') }

        Step 'SFC /scannow'
        $rcSfc = Invoke-ProcessProgress -Exe "$env:SystemRoot\System32\sfc.exe" -Args_ @('/scannow')
        if ($rcSfc -eq 0) { Ok 'system files verified' } else { Skip ('SFC exit ' + $rcSfc + ' (details in CBS.log)') }

        # Superseded components are only cleaned on a healthy store (no /ResetBase:
        # installed updates stay uninstallable)
        if ($rcDism -eq 0 -or $rcDism -eq 3010) {
            Step 'DISM /Cleanup-Image /StartComponentCleanup'
            $rc = Invoke-ProcessProgress -Exe "$env:SystemRoot\System32\Dism.exe" -Args_ @('/Online', '/Cleanup-Image', '/StartComponentCleanup')
            if ($rc -eq 0)        { Ok 'component store optimized' }
            elseif ($rc -eq 3010) { Ok 'component store optimized (reboot to finish)' }
            else                  { Fail ('DISM StartComponentCleanup failed (exit ' + $rc + ')') }
        } else {
            Skip 'component cleanup skipped (store not healthy)'
        }
    }
}

if ($sel['rp']) {
    Banner '17. Old restore points'
    $points = @(Get-ComputerRestorePoint -EA SilentlyContinue | Sort-Object SequenceNumber)
    if ($points.Count -le 1) {
        Skip 'no old restore point (the latest one is always kept)'
    } else {
        if (-not ('LexSR.Native' -as [type])) {
            Add-Type -Namespace LexSR -Name Native -MemberDefinition '[DllImport("srclient.dll")] public static extern int SRRemoveRestorePoint(int index);'
        }
        $removed = 0
        foreach ($rpItem in ($points | Select-Object -First ($points.Count - 1))) {
            if ([LexSR.Native]::SRRemoveRestorePoint([int]$rpItem.SequenceNumber) -eq 0) { $removed++ }
        }
        Ok ('old restore points removed : ' + $removed + ' (latest kept)')
    }
}

# =============================================================================
#  SUMMARY (console + result window)
# =============================================================================
$freeAfter = Get-DiskFree 'C'
$reclaimed = [math]::Round(($freeAfter - $freeBefore), 2)
if ($reclaimed -lt 0) { $reclaimed = 0 }

Banner 'Summary'
if ($script:ok   -gt 0) { Ok   ('operations succeeded   : ' + $script:ok)   } else { Ok   ('operations succeeded   : 0') }
if ($script:skip -gt 0) { Ok   ('skipped / locked       : ' + $script:skip) } else { Ok   ('skipped / locked       : 0') }
if ($script:fail -gt 0) { Fail ('failed                   : ' + $script:fail) } else { Ok   ('failed                   : 0') }
Write-Host ('   Free before : ' + $freeBefore + ' GB    Free after : ' + $freeAfter + ' GB') -ForegroundColor DarkGray
Write-Host ('   ' + $L.sFree + ' : ' + $reclaimed + ' GB') -ForegroundColor Magenta
Write-Host ''
Write-Host '   Note : locked files (component store, pagefile, in-use caches) only free after a reboot.' -ForegroundColor DarkGray
Write-Host '   Done! A reboot frees space taken by locked files.' -ForegroundColor Cyan

# --- Result window -----------------------------------------------------------
try {
    $resXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        Title="__TITLE__" Width="480" Height="300"
        WindowStyle="None" ResizeMode="NoResize" ShowInTaskbar="False"
        WindowStartupLocation="CenterScreen" AllowsTransparency="True"
        Background="Transparent">
    <Border CornerRadius="18" Background="#F00A1220" BorderBrush="#805B8DEF" BorderThickness="1.4" Padding="34">
        <Border.Effect>
            <DropShadowEffect Color="#AA4C7DFF" BlurRadius="28" ShadowDepth="0" Opacity="0.45"/>
        </Border.Effect>
        <Grid>
            <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="*"/>
            </Grid.RowDefinitions>
            <TextBlock Name="DoneTitle" Grid.Row="0" Text="__TITLE__" Foreground="White" FontSize="26" FontWeight="Bold"
                       HorizontalAlignment="Center" TextWrapping="Wrap"
                       FontFamily="Segoe UI Variable Display, Segoe UI"/>
            <TextBlock Grid.Row="1" Text="__SUBTITLE__" Foreground="#FF8E9FC0" FontSize="11" FontWeight="SemiBold"
                       Margin="0,8,0,0" HorizontalAlignment="Center"/>
            <Border Grid.Row="2" Width="220" Height="2" CornerRadius="1" Margin="0,18,0,18"
                    Background="#FF4C7DFF" HorizontalAlignment="Center"/>
            <StackPanel Grid.Row="3" Margin="0,0,0,8">
                <TextBlock Name="StatOk"   Margin="0,2,0,2" Foreground="#FF57D38C" FontSize="14" TextWrapping="Wrap"/>
                <TextBlock Name="StatSkip" Margin="0,2,0,2" Foreground="#FFE8D57A" FontSize="14" TextWrapping="Wrap"/>
                <TextBlock Name="StatFail" Margin="0,2,0,2" Foreground="#FFD97A7A" FontSize="14" TextWrapping="Wrap"/>
                <TextBlock Name="StatFree" Margin="0,14,0,2" Foreground="#FFA9C3F7" FontSize="15" FontWeight="SemiBold" TextWrapping="Wrap"/>
            </StackPanel>
            <StackPanel Grid.Row="4" Orientation="Horizontal" HorizontalAlignment="Center">
                <Button Content="__OK__" Padding="34,9"
                        Background="#FF4C7DFF" Foreground="White" BorderBrush="#FF7C9BFF" BorderThickness="1"
                        FontSize="14" FontWeight="SemiBold" Cursor="Hand"/>
            </StackPanel>
        </Grid>
    </Border>
</Window>
'@
    $resXaml = $resXaml.Replace('__TITLE__',    $L.doneTitle)
    $resXaml = $resXaml.Replace('__SUBTITLE__', $L.doneSub)
    $resXaml = $resXaml.Replace('__OK__',       $L.btnOk)
    $rreader = New-Object System.Xml.XmlNodeReader ([xml]$resXaml)
    $rwin = [Windows.Markup.XamlReader]::Load($rreader)
    # Responsive sizing (small screens / high DPI)
    $rk = [System.Windows.SystemParameters]::WorkArea
    $rw = [double][math]::Min(480.0, ($rk.Width - 60.0))
    if ($rw -lt 320.0) { $rw = [math]::Min(320.0, $rk.Width - 20.0) }
    $rwin.MaxWidth  = $rk.Width
    $rwin.MaxHeight = $rk.Height
    $rwin.Width = $rw
    # Height: fit content, cap to available
    $rwin.SizeToContent = [System.Windows.SizeToContent]::Height
    $rwin.UpdateLayout()
    $cap = [double]($rk.Height - 40.0)
    if ($rwin.ActualHeight -gt $cap) { $rwin.SizeToContent = [System.Windows.SizeToContent]::Manual; $rwin.Height = $cap }
    $rwin.WindowStartupLocation = [System.Windows.WindowStartupLocation]::CenterScreen
    # Drag to move: click anywhere (the OK button stays clickable)
    $rwin.Add_MouseLeftButtonDown({
        param($s, $e)
        if ($e.Source -is [System.Windows.Controls.Button]) { return }
        try { $s.DragMove() } catch { }
    })
    $rwin.FindName('StatOk').Text   = $script:ok   + '  ' + $L.sOk
    $rwin.FindName('StatSkip').Text = $script:skip + '  ' + $L.sSkip
    $rwin.FindName('StatFail').Text = $script:fail + '  ' + $L.sFail
    $rwin.FindName('StatFree').Text = $L.sFree + ' : ' + $reclaimed + ' GB   (before ' + $freeBefore + '  ->  after ' + $freeAfter + ')'
    if (-not $Silent) { $rwin.ShowDialog() | Out-Null }
} catch { }

exit 0



