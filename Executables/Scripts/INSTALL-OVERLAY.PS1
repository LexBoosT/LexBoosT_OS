#Requires -Version 5.1

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# ============================================================
# DPI awareness (before any window is created)
# Per-monitor (v2) first, so the overlay gets the real pixel size of the
# screen it covers, even on a second monitor with another scaling.
# The UI scale itself comes from the resolution (see Layout), not the DPI.
# ============================================================
if (-not ('NativeMethods.DpiV2' -as [type])) {
    Add-Type -Namespace NativeMethods -Name DpiV2 -MemberDefinition @'
[DllImport("user32.dll")]
public static extern bool SetProcessDpiAwarenessContext(IntPtr value);
[DllImport("shcore.dll")]
public static extern int SetProcessDpiAwareness(int value);
[DllImport("user32.dll")]
public static extern bool SetProcessDPIAware();
'@
}
$script:dpiSet = $false
try { $script:dpiSet = [NativeMethods.DpiV2]::SetProcessDpiAwarenessContext([IntPtr](-4)) } catch { }
if (-not $script:dpiSet) { try { $script:dpiSet = ([NativeMethods.DpiV2]::SetProcessDpiAwareness(2) -eq 0) } catch { } }
if (-not $script:dpiSet) { try { [void][NativeMethods.DpiV2]::SetProcessDPIAware() } catch { } }

# UI scale factor: 1.0 at 1920x1080, recomputed by Layout from the real screen size.
$script:scale = 1.0

# ============================================================
# Fast per-frame transparency helper (PS 5.1 / .NET Framework)
# ============================================================
if (-not ('LogoHelper.Trans' -as [type])) {
    try {
        $script:refSD = [System.Drawing.Graphics].Assembly.Location
        Add-Type -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
namespace LogoHelper {
    public static class Trans {
        public static Bitmap MakeTransparent(Bitmap src, int targetSize) {
            Bitmap bmp = new Bitmap(targetSize, targetSize, PixelFormat.Format32bppArgb);
            using (Graphics g = Graphics.FromImage(bmp)) {
                g.InterpolationMode = InterpolationMode.HighQualityBilinear;
                g.DrawImage(src, 0, 0, targetSize, targetSize);
            }
            Rectangle rect = new Rectangle(0, 0, targetSize, targetSize);
            BitmapData data = bmp.LockBits(rect, ImageLockMode.ReadWrite, PixelFormat.Format32bppArgb);
            int len = targetSize * targetSize * 4;
            byte[] bytes = new byte[len];
            Marshal.Copy(data.Scan0, bytes, 0, len);
            for (int i = 0; i < targetSize * targetSize; i++) {
                int o = i * 4;
                if (bytes[o + 2] + bytes[o + 1] + bytes[o] < 30) bytes[o + 3] = 0;
            }
            Marshal.Copy(bytes, 0, data.Scan0, len);
            bmp.UnlockBits(data);
            return bmp;
        }
    }
}
'@ -ReferencedAssemblies $script:refSD
    } catch { }
}

# ============================================================
# Drawing helpers
# ============================================================
# Size is given in points at 1920x1080. The font is made in PIXELS: a point size
# would be enlarged a second time by Windows on a high-DPI screen.
function New-ScaledFont {
    param([string]$Family, [double]$Size, [System.Drawing.FontStyle]$Style, [double]$MinPx = 10)
    $px = [math]::Max($MinPx, $Size * 96.0 / 72.0 * $script:scale)
    return New-Object System.Drawing.Font -ArgumentList @($Family, [single]$px, $Style, [System.Drawing.GraphicsUnit]::Pixel)
}

# Replaces a script-level font (disposing the old one).
function Set-ScriptFont {
    param([string]$Name, [string]$Family, [double]$Size, [System.Drawing.FontStyle]$Style, [double]$MinPx = 10)
    $old = Get-Variable -Scope Script -Name $Name -ValueOnly -ErrorAction SilentlyContinue
    Set-Variable -Scope Script -Name $Name -Value (New-ScaledFont $Family $Size $Style $MinPx)
    if ($old -is [System.Drawing.Font]) { $old.Dispose() }
}

# A length designed at 1920x1080, in pixels for the current screen.
function Px {
    param([double]$Value)
    return [int][math]::Round($Value * $script:scale)
}

function Invoke-AnimatedDots {
    param($g, [string]$BaseText, [System.Drawing.RectangleF]$Rect, $Font, $Brush)
    $dots = ''
    for ($i = 0; $i -lt $script:dotCount; $i++) { $dots += '.' }
    $full = $BaseText + $dots
    $tSz = $g.MeasureString($full, $Font)
    $sx = [single]($Rect.X + ($Rect.Width - $tSz.Width) / 2)
    $sy = [single]($Rect.Y + ($Rect.Height - $Font.Height) / 2)
    $sf = New-Object System.Drawing.StringFormat
    $sf.LineAlignment = [System.Drawing.StringAlignment]::Near
    $g.DrawString($BaseText, $Font, $Brush, $sx, $sy, $sf)
    if ($dots) {
        $g.DrawString($dots, $Font, $Brush, [single]($sx + $g.MeasureString($BaseText, $Font).Width), $sy, $sf)
    }
    $sf.Dispose()
}

function New-RoundRect {
    param([System.Drawing.RectangleF]$Rect, [single]$Radius)
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = $Radius * 2
    $p.AddArc($Rect.X, $Rect.Y, $d, $d, 180, 90)
    $p.AddArc($Rect.Right - $d, $Rect.Y, $d, $d, 270, 90)
    $p.AddArc($Rect.Right - $d, $Rect.Bottom - $d, $d, $d, 0, 90)
    $p.AddArc($Rect.X, $Rect.Bottom - $d, $d, $d, 90, 90)
    $p.CloseFigure()
    return $p
}

function Invoke-SpacedText {
    param($gr, [string]$Text, $Font, $Brush, [single]$CenterX, [single]$Y, [single]$Tracking, [single]$MaxWidth = 0)
    if (-not $Text) { return }
    $chars = $Text.ToCharArray()
    $widths = New-Object single[] $chars.Count
    $baseTotal = [single]0
    for ($i = 0; $i -lt $chars.Count; $i++) {
        $widths[$i] = [single]$gr.MeasureString($chars[$i].ToString(), $Font).Width
        $baseTotal += $widths[$i]
    }
    $tr = [single]$Tracking
    if ($MaxWidth -gt 0 -and $chars.Count -gt 1) {
        $avail = [single]($MaxWidth - $baseTotal)
        if ($avail -lt 0) { $avail = 0 }
        $tr = [single][math]::Min($Tracking, $avail / ($chars.Count - 1))
    }
    $total = $baseTotal
    if ($chars.Count -gt 1) { $total += $tr * ($chars.Count - 1) }
    $x = [single]($CenterX - $total / 2)
    $sf = New-Object System.Drawing.StringFormat
    $sf.LineAlignment = [System.Drawing.StringAlignment]::Near
    for ($i = 0; $i -lt $chars.Count; $i++) {
        $gr.DrawString($chars[$i].ToString(), $Font, $Brush, $x, $Y, $sf)
        $x += $widths[$i] + $tr
    }
    $sf.Dispose()
}

function Invoke-PathGlow {
    param($g, $Path, $Color, [int]$Passes, [int]$BaseAlpha, [single]$Step)
    for ($i = 0; $i -lt $Passes; $i++) {
        $a = [int]($BaseAlpha * (1.0 - ($i / [double]$Passes)))
        if ($a -lt 2) { $a = 2 }
        $pen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb($a, $Color.R, $Color.G, $Color.B), [single]($Step * ($i + 1)))
        $g.DrawPath($pen, $Path)
        $pen.Dispose()
    }
}

function Convert-ToTransparentLogo {
    param([string]$Path)
    $src = [System.Drawing.Image]::FromFile($Path)
    $w = $src.Width
    $h = $src.Height
    $bmp = New-Object System.Drawing.Bitmap($w, $h, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $bmp.SetResolution($src.HorizontalResolution, $src.VerticalResolution)
    $gg = [System.Drawing.Graphics]::FromImage($bmp)
    $gg.DrawImage($src, 0, 0, $w, $h)
    $gg.Dispose()
    $src.Dispose()
    $rect = New-Object System.Drawing.Rectangle(0, 0, $w, $h)
    $data = $bmp.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::ReadWrite, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $len = $w * $h * 4
    $bytes = New-Object byte[] $len
    [System.Runtime.InteropServices.Marshal]::Copy($data.Scan0, $bytes, 0, $len)
    for ($i = 0; $i -lt ($w * $h); $i++) {
        $o = $i * 4
        if (([int]$bytes[$o + 2] + [int]$bytes[$o + 1] + [int]$bytes[$o]) -lt 30) {
            $bytes[$o + 3] = 0
        }
    }
    [System.Runtime.InteropServices.Marshal]::Copy($bytes, 0, $data.Scan0, $len)
    $bmp.UnlockBits($data)
    return $bmp
}

# ============================================================
# State
# ============================================================
$script:logRoot = 'C:\ProgramData\AME\Logs'
$script:ameProcesses = @('AME Wizard Beta', 'AME Wizard', 'AME Beta', 'AME', 'TrustedUninstaller.CLI')
$script:gifPath = Join-Path $PSScriptRoot '..\install.gif'
if (-not (Test-Path -LiteralPath $script:gifPath)) { $script:gifPath = Join-Path $PSScriptRoot 'install.gif' }
$script:maxProcLines = 60   # tall (portrait / 4K) log panels show more lines

$script:readOffset = 0
$script:pending = ''
$script:statusCount = 0
$script:latestStatus = $null
$script:successSeenAt = $null
$script:finished = $false
$script:cmdFinished = $false
$script:errorCount = 0
$script:warningCount = 0
$script:displayed = 0.0
$script:progressMax = 100
$script:startTime = Get-Date
$script:lastPaintMs = 0
$script:summaryShown = $false
$script:closing = $false
$script:allowClose = $false
$script:dotCount = 0
$script:procBuf = New-Object System.Collections.ArrayList
$script:finishMarker = Join-Path $env:TEMP 'LexBoosT_InstallFinished.marker'
Remove-Item -LiteralPath $script:finishMarker -Force -ErrorAction SilentlyContinue

$script:logoFrames = $null
$script:logoFrameProcessed = $null
$script:logoFrameCount = 0
$script:logoFrameIndex = 0
$script:logoDelays = @()
$script:logoElapsed = 0.0
$script:logoAnimImg = $null
$script:logoDisplay = 0

# Text/UI state drawn by the backdrop
$script:titleText = 'Installation in progress'
$script:headText = 'WELCOME TO THE LEXBOOST OS INSTALLATION PROCESS'
$script:statusText = 'Initializing LexBoosT OS...'
$script:statusColor = [System.Drawing.Color]::White
$script:summaryDuration = ''
$script:summaryResult = ''
$script:showSummary = $false
$script:bottomText = 'Some installation steps may take a while — please be patient.'

# ============================================================
# Log helpers
# ============================================================
# The log folder is listed every 3 s only (it was listed every 300 ms).
$script:logPath = $null
$script:logScanAt = [DateTime]::MinValue
function Get-LatestLogFile {
    $now = [DateTime]::UtcNow
    if ($script:logPath -and ($now - $script:logScanAt).TotalSeconds -lt 3) { return $script:logPath }
    $script:logScanAt = $now
    $dirs = @(Get-ChildItem -LiteralPath $script:logRoot -Directory -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
    if (-not $dirs) { return $script:logPath }
    $out = Join-Path $dirs[0].FullName 'Output.txt'
    if (Test-Path -LiteralPath $out) {
        if ($out -ne $script:logPath) { $script:readOffset = 0; $script:pending = '' }
        $script:logPath = $out
    }
    return $script:logPath
}

function Read-NewLogLines {
    param([string]$LogFile)
    if (-not $LogFile) { return @() }
    $fs = $null
    try {
        $fs = [System.IO.File]::Open($LogFile, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $len = [int]$fs.Length
        if ($len -lt $script:readOffset) { $script:readOffset = 0 }
        if ($len -eq $script:readOffset) { $fs.Dispose(); return @() }
        [void]$fs.Seek($script:readOffset, [System.IO.SeekOrigin]::Begin)
        $count = $len - $script:readOffset
        $buf = New-Object byte[] $count
        $read = $fs.Read($buf, 0, $count)
        $script:readOffset = $len
        $chunk = [System.Text.Encoding]::UTF8.GetString($buf, 0, $read)
        $script:pending += $chunk
        $parts = $script:pending -split "`r?`n"
        if ($script:pending.EndsWith("`n") -or $script:pending.EndsWith("`r")) {
            $script:pending = ''
            return $parts
        }
        $script:pending = $parts[$parts.Count - 1]
        if ($parts.Count -gt 1) { return $parts[0..($parts.Count - 2)] }
        return @()
    } catch { return @() }
    finally { if ($fs) { $fs.Dispose() } }
}

function Add-ProcLine {
    param([string]$Text, [System.Drawing.Color]$Color)
    [void]$script:procBuf.Add([PSCustomObject]@{ Text = $Text; Color = $Color; Fit = $null; FitW = -1 })
    $script:termDirty = $true
    while ($script:procBuf.Count -gt $script:maxProcLines) { $script:procBuf.RemoveAt(0) }
}

function Update-FromLog {
    $log = Get-LatestLogFile
    if (-not $log) { return }
    $newLines = Read-NewLogLines $log
    if ($newLines.Count -eq 0) {
        if ($script:successSeenAt -and ((Get-Date) - $script:successSeenAt).TotalSeconds -ge 2) {
            $script:finished = $true
        }
        return
    }
    $script:successSeenAt = $null

    foreach ($ln in $newLines) {
        $trim = $ln.Trim()
        if (-not $trim) { continue }

        if ($trim -match '^\[Status\]\s*(.+)$') {
            $script:statusCount++
            $script:latestStatus = $Matches[1].Trim()
        }
        elseif ($trim -match '^\[Error\]') {
            $script:errorCount++
            Add-ProcLine $trim ([System.Drawing.Color]::FromArgb(255, 90, 90))
        }
        elseif ($trim -match '^\[Process \| Err \|.*?\]\s*(.*)$') {
            $script:errorCount++
            Add-ProcLine $Matches[1].Trim() ([System.Drawing.Color]::FromArgb(255, 90, 90))
        }
        elseif ($trim -match '^\[Process \| Out \|.*?\]\s*(.*)$') {
            $content = $Matches[1].Trim()
            if ($content -match 'FAIL=([1-9]\d*)') { $script:warningCount += [int]$Matches[1] }
            if ($content -match 'Success|OK=') {
                Add-ProcLine $content ([System.Drawing.Color]::FromArgb(0, 255, 136))
            } elseif ($content -match '\[INFO\]') {
                Add-ProcLine $content ([System.Drawing.Color]::FromArgb(175, 180, 190))
            } else {
                Add-ProcLine $content ([System.Drawing.Color]::FromArgb(120, 125, 135))
            }
        }

        if ($trim -match 'Running.*FINISH-INSTALL\.CMD') {
            $script:cmdFinished = $true
        }
    }

    $lastLine = ''
    for ($i = $newLines.Count - 1; $i -ge 0; $i--) {
        if ($newLines[$i].Trim()) { $lastLine = $newLines[$i].Trim(); break }
    }
    if ($lastLine -match '^\[Process \| Out \|.*?\] Success!$') {
        $script:successSeenAt = Get-Date
    }
}

# ============================================================
# Screen + UI helpers
# ============================================================
function Get-OverlayScreen {
    foreach ($p in $script:ameProcesses) {
        $procs = Get-Process -Name $p -ErrorAction SilentlyContinue
        foreach ($pr in $procs) {
            if ($pr.MainWindowHandle -ne [IntPtr]::Zero) {
                $s = [System.Windows.Forms.Screen]::FromHandle($pr.MainWindowHandle)
                if ($s) { return $s }
            }
        }
    }
    $pt = [System.Windows.Forms.Cursor]::Position
    foreach ($s in [System.Windows.Forms.Screen]::AllScreens) {
        if ($s.Bounds.Contains($pt)) { return $s }
    }
    return [System.Windows.Forms.Screen]::PrimaryScreen
}

function Format-Duration {
    param([TimeSpan]$Dur)
    if ($Dur.TotalHours -ge 1) { return '{0}h {1}m {2}s' -f [int]$Dur.TotalHours, $Dur.Minutes, $Dur.Seconds }
    if ($Dur.TotalMinutes -ge 1) { return '{0}m {1}s' -f [int]$Dur.TotalMinutes, $Dur.Seconds }
    return '{0}s' -f $Dur.Seconds
}

function Close-Overlay {
    if ($script:closing) { return }
    $script:closing = $true
    $bgTimer.Stop(); $timer.Stop()
    [System.Windows.Forms.Cursor]::Show()
    $script:allowClose = $true
    $form.Close()
}

# ============================================================
# Auto-fit font: biggest size (points at 1920x1080) whose text
# still fits the given width in pixels. GDI+ text width scales
# linearly with the size, so one measure is enough.
# ============================================================
function Get-FitFontSize {
    param($g, [string]$Text, [string]$Family, [double]$MaxSize, [System.Drawing.FontStyle]$Style, [double]$MaxWidth, [double]$MinPx = 9)
    if (-not $Text -or -not $g -or $MaxWidth -le 1) { return $MaxSize }
    $f = New-ScaledFont $Family $MaxSize $Style 0
    $tw = $g.MeasureString($Text, $f).Width
    $f.Dispose()
    if ($tw -le $MaxWidth) { return $MaxSize }
    $size = $MaxSize * ($MaxWidth / $tw) * 0.98
    $minSize = $MinPx * 72.0 / 96.0 / $script:scale
    return [math]::Max($minSize, $size)
}

# Status line: fitted again each time its text changes (up to 2 lines in its frame).
function Update-StatusFont {
    if (-not $script:cardRect) { return }
    $mg = [System.Drawing.Graphics]::FromHwnd($script:backdrop.Handle)
    try {
        $script:fitStatusSize = Get-FitFontSize $mg $script:statusText 'Segoe UI' 16 ([System.Drawing.FontStyle]::Regular) ([double](($script:cardRect.Width - (Px 40)) * 1.8)) 11
    } finally { $mg.Dispose() }
    Set-ScriptFont 'fontStatus' 'Segoe UI' $script:fitStatusSize ([System.Drawing.FontStyle]::Regular) 11
    $script:statusFitFor = $script:statusText
}

# ============================================================
# Layout: every size follows the screen resolution.
# Designed for 1920x1080 (1080x1920 on a portrait screen), so the
# overlay keeps the same look from 1024x768 / 1280x720 up to 4K-5K.
# Wide screens: card + log side by side. Narrow or portrait screens:
# card on top, log below. Every row is measured with its real font,
# so nothing leaves its frame.
# ============================================================
function Layout {
    $W = $form.ClientSize.Width
    $H = $form.ClientSize.Height
    if ($W -lt 1 -or $H -lt 1) { return }

    $stacked = ($W -lt $H * 1.2)
    if ($stacked) { $refW = 1080.0; $refH = 1920.0 } else { $refW = 1920.0; $refH = 1080.0 }
    $script:scale = [math]::Max(0.5, [math]::Min(4.0, [math]::Min($W / $refW, $H / $refH)))

    # ---- widths: side by side, or stacked when the screen is too narrow ----
    $margin = Px 48
    $gap = Px 20
    $availW = $W - 2 * $margin
    if (-not $stacked) {
        $termW = [int][math]::Min($availW * 0.46, (Px 1100))
        $cardW = [int][math]::Min((Px 860), $availW - $gap - $termW)
        if ($cardW -lt (Px 420)) { $stacked = $true }
    }
    if ($stacked) {
        $cardW = [int][math]::Min((Px 900), $availW)
        $termW = $cardW
    }

    # ---- fonts, fitted to the card / screen width ----
    $bold = [System.Drawing.FontStyle]::Bold
    $regular = [System.Drawing.FontStyle]::Regular
    $mg = [System.Drawing.Graphics]::FromHwnd($script:backdrop.Handle)
    try {
        $inner = [double]($cardW - (Px 56))
        $script:fitHeadSize = Get-FitFontSize $mg $script:headText 'Segoe UI' 13 $bold $inner 9
        $script:fitTitleSize = Get-FitFontSize $mg ($script:titleText + '...') 'Segoe UI' 25 $bold $inner 14
        $script:fitStatusSize = Get-FitFontSize $mg $script:statusText 'Segoe UI' 16 $regular ([double](($cardW - (Px 40)) * 1.8)) 11
        $script:fitFooterSize = Get-FitFontSize $mg $script:bottomText 'Segoe UI' 12 $regular ([double]($W * 0.88)) 9
        Set-ScriptFont 'fontHead' 'Segoe UI' $script:fitHeadSize $bold 9
        Set-ScriptFont 'fontTitle' 'Segoe UI' $script:fitTitleSize $bold 14
        Set-ScriptFont 'fontStatus' 'Segoe UI' $script:fitStatusSize $regular 11
        Set-ScriptFont 'fontSmall' 'Segoe UI' 12 $regular 10
        Set-ScriptFont 'fontPercent' 'Segoe UI' 13 $bold 10
        Set-ScriptFont 'fontHack' 'Consolas' 10 $regular 9
        Set-ScriptFont 'fontFooter' 'Segoe UI' $script:fitFooterSize $regular 9
        Set-ScriptFont 'fontTermTitle' 'Segoe UI' 10 $bold 9
        $script:statusFitFor = $script:statusText
        $pctW = [int]$mg.MeasureString('100%', $script:fontPercent).Width
    } finally { $mg.Dispose() }

    # ---- rows of the card, measured with their real fonts ----
    $insetY = Px 26
    $headH = [int]($script:fontHead.Height * 1.6)
    $titleH = [int]($script:fontTitle.Height * 1.35)
    $logoGapTop = Px 16
    $logoGapBot = Px 18
    $statusH = [int]($script:fontStatus.Height * 2.3)
    $barH = [int][math]::Max((Px 18), $script:fontPercent.Height + (Px 6))
    $barGap = Px 16
    $script:sumLineH = [int]($script:fontSmall.Height + (Px 4))
    $summaryH = 2 * $script:sumLineH + (Px 8)
    $fixedH = 2 * $insetY + $headH + $titleH + $logoGapTop + $logoGapBot + $statusH + $barGap + $barH + $barGap + $summaryH

    # ---- footer at the bottom, sized from its font ----
    $script:footerTextH = [int]($script:fontFooter.Height * 1.5)
    $script:footerY = [int][math]::Min($H * 0.90, $H - (Px 14) - $script:footerTextH - (Px 10))
    $topY = [int]($H * 0.05)
    $areaH = $script:footerY - (Px 18) - $topY

    # ---- card height: the logo takes what is left, down to nothing on tiny screens ----
    if ($stacked) {
        $termMin = [int][math]::Max((Px 160), 5 * ($script:fontHack.Height + 4) + (Px 50))
        $cardMax = $areaH - $gap - $termMin
        $logoWant = [math]::Min($script:logoDisplay, [math]::Min($cardW * 0.40, $H * 0.20))
    } else {
        $cardMax = $areaH
        $logoWant = [math]::Min($script:logoDisplay, [math]::Min($cardW * 0.40, $H * 0.30))
    }
    $logoSz = [int][math]::Min($logoWant, $cardMax - $fixedH)
    if ($logoSz -lt (Px 40)) { $logoSz = 0 }
    $cardH = [int]($fixedH + $logoSz)

    if ($stacked) {
        $termH = [int][math]::Min((Px 900), $areaH - $gap - $cardH)
        if ($termH -lt (Px 80)) { $termH = Px 80 }
        $groupH = $cardH + $gap + $termH
        $cardX = [int](($W - $cardW) / 2)
        $cardY = [int]($topY + [math]::Max(0, ($areaH - $groupH) / 2))
        $termX = [int](($W - $termW) / 2)
        $termY = $cardY + $cardH + $gap
    } else {
        $groupW = $cardW + $gap + $termW
        $cardX = [int](($W - $groupW) / 2)
        $cardY = [int]($topY + [math]::Max(0, ($areaH - $cardH) / 2))
        $termH = [int][math]::Max([math]::Min($cardH, (Px 220)), $cardH * 0.85)
        $termX = $cardX + $cardW + $gap
        $termY = [int]($cardY + ($cardH - $termH) / 2)
    }
    $script:cardRect = New-Object System.Drawing.RectangleF([single]$cardX, [single]$cardY, [single]$cardW, [single]$cardH)
    $script:cardRadius = [single](Px 18)
    $script:termRect = New-Object System.Drawing.RectangleF([single]$termX, [single]$termY, [single]$termW, [single]$termH)
    $script:termRadius = [single](Px 14)
    $script:hackerPad = Px 14

    # ---- headline / title (centered on the CARD) ----
    $y = $cardY + $insetY
    $script:headRect = New-Object System.Drawing.RectangleF([single]$cardX, [single]$y, [single]$cardW, [single]$headH)
    $script:headY = [single]($y + ($headH - $script:fontHead.Height) / 2)
    $y += $headH
    $script:titleY = $y
    $script:titleRect = New-Object System.Drawing.RectangleF([single]$cardX, [single]$y, [single]$cardW, [single]$titleH)
    $y += $titleH + $logoGapTop

    # ---- logo (with orbital ring) ----
    $script:logoW = $logoSz
    $script:logoH = $logoSz
    $script:logoCX = [single]($cardX + $cardW / 2)
    $script:logoCY = [single]($y + $logoSz / 2)
    $script:logoX = [int]($script:logoCX - $logoSz / 2)
    $script:logoY = [int]($script:logoCY - $logoSz / 2)
    # GIF frames are prepared at the exact display size: new size = prepare them again
    if ($script:logoAnimImg -and $script:logoFrameCount -gt 0 -and $script:logoProcSize -ne $logoSz) {
        for ($i = 0; $i -lt $script:logoFrameCount; $i++) {
            if ($script:logoFrames[$i]) { $script:logoFrames[$i].Dispose(); $script:logoFrames[$i] = $null }
            $script:logoFrameProcessed[$i] = $false
        }
        $script:logoProcSize = $logoSz
    }
    $y += $logoSz + $logoGapBot

    # ---- pre-render orbital ring (avoids per-frame GDI+ allocation) ----
    if ($script:ringFrames) { foreach ($b in $script:ringFrames) { if ($b) { $b.Dispose() } } }
    $script:ringFrames = $null
    if ($logoSz -gt 0) {
        $ringR = [single]($logoSz * 0.52)
        $diam = [int]([math]::Ceiling($ringR * 2 * 1.15))
        $script:ringFrames = New-Object object[] 36
        for ($i = 0; $i -lt 36; $i++) {
            $bmp = New-Object System.Drawing.Bitmap($diam, $diam)
            $bg = [System.Drawing.Graphics]::FromImage($bmp)
            $bg.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
            $cx = $diam / 2
            $rr = New-Object System.Drawing.RectangleF([single]($cx - $ringR), [single]($cx - $ringR), [single]($ringR * 2), [single]($ringR * 2))
            $base = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(70, 120, 130, 180), [single][math]::Max(1, 1.2 * $script:scale))
            $bg.DrawEllipse($base, $rr.X, $rr.Y, $rr.Width, $rr.Height)
            $base.Dispose()
            $pa = New-Object System.Drawing.Pen($script:ringA, [single][math]::Max(1.5, 2.4 * $script:scale))
            $pa.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
            $pa.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
            $ang = [single]($i * 10)
            $bg.DrawArc($pa, $rr, $ang, 90)
            $pa.Dispose()
            $pb = New-Object System.Drawing.Pen($script:ringB, [single][math]::Max(1.5, 2.4 * $script:scale))
            $pb.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
            $pb.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
            $bg.DrawArc($pb, $rr, ($ang + 180) % 360, 90)
            $pb.Dispose()
            $bg.Dispose()
            $script:ringFrames[$i] = $bmp
        }
        $script:animStep = [int]($diam / 2)
    }

    # ---- status (centered on the CARD, up to 2 lines) ----
    $script:statusY = $y
    $script:statusRect = New-Object System.Drawing.RectangleF([single]$cardX, [single]$y, [single]$cardW, [single]$statusH)
    $y += $statusH + $barGap

    # ---- progress bar + percent chip, centered together on the CARD ----
    $script:chipW = [int][math]::Max((Px 56), $pctW + (Px 14))
    $script:chipH = $barH
    $chipGap = Px 12
    $script:barW = [int][math]::Min($cardW * 0.58, $cardW - (Px 40) - $chipGap - $script:chipW)
    $script:barH = $barH
    $script:barX = [int]($cardX + ($cardW - ($script:barW + $chipGap + $script:chipW)) / 2)
    $script:barY = $y
    $script:chipX = $script:barX + $script:barW + $chipGap
    $script:chipY = $y
    $y += $barH + $barGap

    # ---- summary (2 lines, room kept from the start; step / time while running) ----
    $script:summaryY = $y

    # ---- what changes every frame: the card only (+ the log panel when a line comes) ----
    $pad = Px 24
    $script:cardDirty = New-Object System.Drawing.Rectangle(([int]$cardX - $pad), ([int]$cardY - $pad), ([int]$cardW + 2 * $pad), ([int]$cardH + 2 * $pad))
    $script:termDirtyRect = New-Object System.Drawing.Rectangle(([int]$termX - 2), ([int]$termY - 2), ([int]$termW + 4), ([int]$termH + 4))

    Build-StaticLayer $W $H
}

# ============================================================
# Build UI
# ============================================================
$script:screen = Get-OverlayScreen
$screenW = $script:screen.Bounds.Width
$screenH = $script:screen.Bounds.Height

$script:logoDisplay = [int][math]::Min($screenW * 0.34, $screenH * 0.30)
$script:logoFrames = $null
$script:logoFrameProcessed = $null
$script:logoFrameCount = 0
$script:logoFrameIndex = 0
$script:logoDelays = @()
$script:logoElapsed = 0.0
$script:logoAnimImg = $null
if (Test-Path -LiteralPath $script:gifPath) {
    if ('LogoHelper.Trans' -as [type]) {
        try {
            $script:logoAnimImg = [System.Drawing.Image]::FromFile($script:gifPath)
            $script:logoFrameCount = $script:logoAnimImg.GetFrameCount([System.Drawing.Imaging.FrameDimension]::Time)
            $script:logoFrames = New-Object object[] $script:logoFrameCount
            $script:logoFrameProcessed = New-Object bool[] $script:logoFrameCount
            try {
                $prop = $script:logoAnimImg.GetPropertyItem(20736)
                for ($i = 0; $i -lt $script:logoFrameCount; $i++) {
                    $off = $i * 4
                    if (($off + 4) -le $prop.Value.Length) { $d = [BitConverter]::ToUInt32($prop.Value, $off) / 100.0 } else { $d = 0.08 }
                    if ($d -le 0) { $d = 0.08 }
                    $script:logoDelays += $d
                }
            } catch {
                for ($i = 0; $i -lt $script:logoFrameCount; $i++) { $script:logoDelays += 0.08 }
            }
        } catch {
            $script:logoFrames = $null
            $script:logoFrameCount = 0
        }
    } else {
        try {
            $script:logoFrames = @(Convert-ToTransparentLogo $script:gifPath)
            $script:logoFrameProcessed = @($true)
            $script:logoFrameCount = 1
            $script:logoDelays = @(0.08)
        } catch {
            $script:logoFrames = $null
            $script:logoFrameCount = 0
        }
    }
}

# Text sizes: auto-fit values measured in Layout() win over the defaults,
# so long lines (head line, status, footer) shrink to stay inside their frame.
$script:fitHeadSize = 13
$script:fitTitleSize = 25
$script:fitStatusSize = 16
$script:fitFooterSize = 12
$script:statusFitFor = ''
$script:sumLineH = 24
$script:footerTextH = 40
$script:footerY = 0
$script:fontHead = New-ScaledFont 'Segoe UI' $script:fitHeadSize ([System.Drawing.FontStyle]::Bold)
$script:fontTitle = New-ScaledFont 'Segoe UI' $script:fitTitleSize ([System.Drawing.FontStyle]::Bold)
$script:fontStatus = New-ScaledFont 'Segoe UI' $script:fitStatusSize ([System.Drawing.FontStyle]::Regular)
$script:fontSmall = New-ScaledFont 'Segoe UI' 12 ([System.Drawing.FontStyle]::Regular)
$script:fontPercent = New-ScaledFont 'Segoe UI' 11 ([System.Drawing.FontStyle]::Bold)
$script:fontHack = New-ScaledFont 'Consolas' 10 ([System.Drawing.FontStyle]::Regular)
$script:fontFooter = New-ScaledFont 'Segoe UI' $script:fitFooterSize ([System.Drawing.FontStyle]::Regular)
$script:fontTermTitle = New-ScaledFont 'Segoe UI' 10 ([System.Drawing.FontStyle]::Bold)
$script:brushWhite = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::White)
$script:brushHead = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(150, 160, 190))
$script:brushCyan = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(0, 229, 255))
$script:brushGray = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(175, 180, 190))
$script:brushDim = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(140, 145, 155))
$script:brushFooter = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(120, 150, 175))
$script:brushTrack = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(200, 24, 26, 34))
$script:brushCardFill = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(46, 16, 18, 26))
$script:brushCardBorder = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(120, 100, 110, 140), 1)
$script:brushTermFill = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(110, 10, 12, 17))
$script:brushTermBorder = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(110, 70, 90, 110), 1)
$script:penBorder = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(80, 150, 155, 170))
$script:fmtCenter = New-Object System.Drawing.StringFormat
$script:fmtCenter.Alignment = [System.Drawing.StringAlignment]::Center
$script:fmtCenter.LineAlignment = [System.Drawing.StringAlignment]::Center
$script:fmtLeft = New-Object System.Drawing.StringFormat
$script:fmtLeft.Alignment = [System.Drawing.StringAlignment]::Near
$script:fmtLeft.LineAlignment = [System.Drawing.StringAlignment]::Near

$script:rand = New-Object System.Random
$script:termDirty = $true
$script:staticLayer = $null
$script:termHdrH = 30
$script:doneAt = $null
$script:ringA = [System.Drawing.Color]::FromArgb(210, 0, 229, 255)
$script:ringB = [System.Drawing.Color]::FromArgb(170, 124, 77, 255)
$script:cardDirty = New-Object System.Drawing.Rectangle(0, 0, 1, 1)
$script:termDirtyRect = New-Object System.Drawing.Rectangle(0, 0, 1, 1)
$script:logoProcSize = -1

# Brushes of the log lines, made once per colour and fade step (no allocation per frame).
$script:lineBrushes = @{}
function Get-LineBrush {
    param([System.Drawing.Color]$Color, [double]$Fade)
    $q = [int][math]::Round($Fade * 10)
    $key = '{0}:{1}' -f $Color.ToArgb(), $q
    $b = $script:lineBrushes[$key]
    if (-not $b) {
        $f = $q / 10.0
        $b = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb([int]($Color.R * $f), [int]($Color.G * $f), [int]($Color.B * $f)))
        $script:lineBrushes[$key] = $b
    }
    return $b
}

# Longest start of the text that fits (binary search, done once per line and width).
function Get-FitText {
    param($g, [string]$Text, [single]$MaxW)
    if ($g.MeasureString($Text, $script:fontHack).Width -le $MaxW) { return $Text }
    $lo = 1; $hi = $Text.Length
    while ($lo -lt $hi) {
        $mid = [int][math]::Floor(($lo + $hi + 1) / 2)
        if ($g.MeasureString($Text.Substring(0, $mid) + '...', $script:fontHack).Width -le $MaxW) { $lo = $mid } else { $hi = $mid - 1 }
    }
    return $Text.Substring(0, $lo).TrimEnd() + '...'
}

# Soft light: radial gradient that fades out to transparent (bell-shaped falloff).
function Fill-SoftEllipse {
    param($g, [double]$Cx, [double]$Cy, [double]$Rx, [double]$Ry, [System.Drawing.Color]$Color)
    if ($Rx -lt 1 -or $Ry -lt 1) { return }
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    $p.AddEllipse([single]($Cx - $Rx), [single]($Cy - $Ry), [single](2 * $Rx), [single](2 * $Ry))
    $b = New-Object System.Drawing.Drawing2D.PathGradientBrush($p)
    $b.CenterColor = $Color
    $b.SurroundColors = [System.Drawing.Color[]]@([System.Drawing.Color]::FromArgb(0, $Color.R, $Color.G, $Color.B))
    $b.SetSigmaBellShape(1.0, 1.0)
    $g.FillPath($b, $p)
    $b.Dispose(); $p.Dispose()
}

function Draw-PartialPolyline {
    param($g, $Pen, [System.Drawing.PointF[]]$Pts, [double]$T)
    if ($T -le 0) { return }
    $lens = @(); $total = 0.0
    for ($i = 1; $i -lt $Pts.Count; $i++) {
        $l = [math]::Sqrt([math]::Pow($Pts[$i].X - $Pts[$i - 1].X, 2) + [math]::Pow($Pts[$i].Y - $Pts[$i - 1].Y, 2))
        $lens += $l; $total += $l
    }
    $left = $total * [math]::Min(1.0, $T)
    for ($i = 1; $i -lt $Pts.Count -and $left -gt 0; $i++) {
        $a = $Pts[$i - 1]; $b = $Pts[$i]; $l = $lens[$i - 1]
        if ($left -ge $l) { $g.DrawLine($Pen, $a, $b) }
        else {
            $f = $left / $l
            $g.DrawLine($Pen, $a, (New-Object System.Drawing.PointF([single]($a.X + ($b.X - $a.X) * $f), [single]($a.Y + ($b.Y - $a.Y) * $f))))
        }
        $left -= $l
    }
}

# ============================================================
# Static layer: everything that never moves, drawn ONCE per layout
# (background, lights, stars, card glass, log frame, head line,
# footer). Each frame only copies the repainted part of it.
# ============================================================
function Build-StaticLayer {
    param([int]$W, [int]$H)
    $bmp = New-Object System.Drawing.Bitmap($W, $H, [System.Drawing.Imaging.PixelFormat]::Format32bppPArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    try {
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAlias
        $g.Clear([System.Drawing.Color]::Black)
        $cr = $script:cardRect
        $tr = $script:termRect
        $gx1 = [math]::Min($cr.X, $tr.X); $gy1 = [math]::Min($cr.Y, $tr.Y)
        $gx2 = [math]::Max($cr.Right, $tr.Right); $gy2 = [math]::Max($cr.Bottom, $tr.Bottom)

        # ---- deep blue-violet halo behind the card + log, two soft lights ----
        Fill-SoftEllipse $g (($gx1 + $gx2) / 2) (($gy1 + $gy2) / 2) ($W * 0.62) ($H * 0.72) ([System.Drawing.Color]::FromArgb(70, 34, 26, 90))
        Fill-SoftEllipse $g ($W * 0.22) ($H * 0.28) ($H * 0.45) ($H * 0.45) ([System.Drawing.Color]::FromArgb(34, 0, 229, 255))
        Fill-SoftEllipse $g ($W * 0.80) ($H * 0.74) ($H * 0.52) ($H * 0.52) ([System.Drawing.Color]::FromArgb(40, 124, 77, 255))

        # ---- star field (fixed: no per-frame cost) ----
        $rnd = New-Object System.Random(7)
        $stars = [int][math]::Min(260, 90 * ($W * $H) / (1920.0 * 1080.0))
        for ($i = 0; $i -lt $stars; $i++) {
            $sr = [single][math]::Max(0.6, (0.5 + $rnd.NextDouble() * 1.3) * $script:scale)
            $sb = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb((25 + $rnd.Next(110)), 230, 236, 255))
            $g.FillEllipse($sb, [single]($rnd.NextDouble() * $W), [single]($rnd.NextDouble() * $H), $sr, $sr)
            $sb.Dispose()
        }

        # ---- soft coloured glow around the card ----
        $cpath = New-RoundRect $cr $script:cardRadius
        for ($i = 1; $i -le 9; $i++) {
            $a = [int](18 * (1.0 - $i / 10.0))
            $pen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb($a, 90, 120, 255), [single]((Px 3) * $i))
            $g.DrawPath($pen, $cpath)
            $pen.Dispose()
        }

        # ---- glass card: vertical gradient, cyan -> violet border, top highlight ----
        $fill = New-Object System.Drawing.Drawing2D.LinearGradientBrush($cr, [System.Drawing.Color]::FromArgb(120, 30, 34, 54), [System.Drawing.Color]::FromArgb(86, 12, 14, 24), [System.Drawing.Drawing2D.LinearGradientMode]::Vertical)
        $g.FillPath($fill, $cpath); $fill.Dispose()
        $bb = New-Object System.Drawing.Drawing2D.LinearGradientBrush($cr, [System.Drawing.Color]::FromArgb(170, 0, 229, 255), [System.Drawing.Color]::FromArgb(170, 124, 77, 255), [System.Drawing.Drawing2D.LinearGradientMode]::ForwardDiagonal)
        $bp = New-Object System.Drawing.Pen($bb, [single][math]::Max(1, 1.2 * $script:scale))
        $g.DrawPath($bp, $cpath); $bp.Dispose(); $bb.Dispose()
        $cpath.Dispose()
        $hlX1 = [single]($cr.X + $script:cardRadius)
        $hlX2 = [single]($cr.Right - $script:cardRadius)
        $hl = New-Object System.Drawing.Drawing2D.LinearGradientBrush((New-Object System.Drawing.RectangleF($hlX1, [single]$cr.Y, [single]($hlX2 - $hlX1), 1)), [System.Drawing.Color]::FromArgb(0, 255, 255, 255), [System.Drawing.Color]::FromArgb(110, 210, 230, 255), [System.Drawing.Drawing2D.LinearGradientMode]::Horizontal)
        $hl.SetSigmaBellShape(0.6)
        $hlPen = New-Object System.Drawing.Pen($hl, [single][math]::Max(1, $script:scale))
        $g.DrawLine($hlPen, $hlX1, [single]($cr.Y + 1), $hlX2, [single]($cr.Y + 1))
        $hlPen.Dispose(); $hl.Dispose()

        # ---- log panel frame + header ----
        $tpath = New-RoundRect $tr $script:termRadius
        $tf = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(150, 8, 10, 16))
        $g.FillPath($tf, $tpath); $tf.Dispose()
        $tb = New-Object System.Drawing.Drawing2D.LinearGradientBrush($tr, [System.Drawing.Color]::FromArgb(100, 0, 229, 255), [System.Drawing.Color]::FromArgb(100, 124, 77, 255), [System.Drawing.Drawing2D.LinearGradientMode]::ForwardDiagonal)
        $tp = New-Object System.Drawing.Pen($tb, [single][math]::Max(1, $script:scale))
        $g.DrawPath($tp, $tpath); $tp.Dispose(); $tb.Dispose()
        $tpath.Dispose()
        $script:termHdrH = [int][math]::Max((30 * $script:scale), $script:fontTermTitle.Height + 12 * $script:scale)
        $dotX = [single]($tr.X + 16 * $script:scale)
        $dotY = [single]($tr.Y + $script:termHdrH / 2)
        $dr = [single](4 * $script:scale)
        $dg = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(60, 80, 250, 140))
        $g.FillEllipse($dg, [single]($dotX - 2 * $dr), [single]($dotY - 2 * $dr), [single](4 * $dr), [single](4 * $dr)); $dg.Dispose()
        $dd = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(240, 80, 250, 140))
        $g.FillEllipse($dd, [single]($dotX - $dr), [single]($dotY - $dr), [single](2 * $dr), [single](2 * $dr)); $dd.Dispose()
        $g.DrawString('LIVE INSTALL LOG', $script:fontTermTitle, $script:brushHead, [single]($dotX + 12 * $script:scale), [single]($tr.Y + ($script:termHdrH - $script:fontTermTitle.Height) / 2), $script:fmtLeft)
        $sep = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(60, 90, 110, 140), 1)
        $g.DrawLine($sep, [single]($tr.X + 12 * $script:scale), [single]($tr.Y + $script:termHdrH), [single]($tr.Right - 12 * $script:scale), [single]($tr.Y + $script:termHdrH))
        $sep.Dispose()

        # ---- eyebrow head line (spaced caps) ----
        Invoke-SpacedText $g $script:headText $script:fontHead $script:brushHead ([single]($cr.X + $cr.Width / 2)) ([single]$script:headY) ([single](3 * $script:scale)) ([single]($cr.Width - (Px 56)))

        # ---- footer: gradient hairline + patience note ----
        $flX1 = [single]($W * 0.20)
        $flX2 = [single]($W * 0.80)
        $fl = New-Object System.Drawing.Drawing2D.LinearGradientBrush((New-Object System.Drawing.RectangleF($flX1, [single]$script:footerY, [single]($flX2 - $flX1), 1)), [System.Drawing.Color]::FromArgb(0, 0, 229, 255), [System.Drawing.Color]::FromArgb(120, 124, 77, 255), [System.Drawing.Drawing2D.LinearGradientMode]::Horizontal)
        $fl.SetSigmaBellShape(0.4)
        $flPen = New-Object System.Drawing.Pen($fl, 1)
        $g.DrawLine($flPen, $flX1, [single]$script:footerY, $flX2, [single]$script:footerY)
        $flPen.Dispose(); $fl.Dispose()
        $rBot = New-Object System.Drawing.RectangleF(0, [single]($script:footerY + 14 * $script:scale), [single]$W, [single]$script:footerTextH)
        $g.DrawString($script:bottomText, $script:fontFooter, $script:brushFooter, $rBot, $script:fmtCenter)
    } finally { $g.Dispose() }
    $old = $script:staticLayer
    $script:staticLayer = $bmp
    if ($old) { $old.Dispose() }
    $script:termDirty = $true
}

# ============================================================
# Dynamic parts
# ============================================================
function Draw-LogLines {
    param($g)
    $tr = $script:termRect
    $lh = [int]($script:fontHack.Height + 4)
    $tx = [single]($tr.X + 14 * $script:scale)
    $ty = [single]($tr.Y + $script:termHdrH + 10 * $script:scale)
    $maxLines = [int][math]::Floor(($tr.Height - $script:termHdrH - 16 * $script:scale) / $lh)
    if ($maxLines -lt 1) { $maxLines = 1 }
    $maxTextW = [single]($tr.Width - 28 * $script:scale)
    $n = $script:procBuf.Count
    if ($n -eq 0) {
        $g.DrawString('Awaiting installer output...', $script:fontHack, $script:brushDim, $tx, $ty, $script:fmtLeft)
        return
    }
    $start = [math]::Max(0, $n - $maxLines)
    $shown = $n - $start
    for ($i = $start; $i -lt $n; $i++) {
        $item = $script:procBuf[$i]
        if ($item.FitW -ne $maxTextW) { $item.Fit = Get-FitText $g $item.Text $maxTextW; $item.FitW = $maxTextW }
        $fade = 0.35 + 0.65 * (($i - $start + 1) / $shown)
        $g.DrawString($item.Fit, $script:fontHack, (Get-LineBrush $item.Color $fade), $tx, [single]($ty + ($i - $start) * $lh), $script:fmtLeft)
    }
}

function Draw-CardDynamic {
    param($g, [double]$tSec)
    $script:dotCount = [int][math]::Floor($tSec / 0.35) % 4

    # ---- title (animated dots while running) ----
    if (-not $script:showSummary) {
        Invoke-AnimatedDots $g $script:titleText $script:titleRect $script:fontTitle $script:brushWhite
    } else {
        $g.DrawString($script:titleText, $script:fontTitle, $script:brushWhite, $script:titleRect, $script:fmtCenter)
    }

    # ---- orbital ring + logo, or the end animation ----
    if ($script:logoW -gt 0) {
        if ($script:ringFrames) {
            $rf = $script:ringFrames[[int][math]::Floor($tSec * 3) % 36]
            $g.DrawImage($rf, [single]($script:logoCX - $script:animStep), [single]($script:logoCY - $script:animStep), [single]$rf.Width, [single]$rf.Height)
        }
        $frame = $null
        if ($script:logoFrames -and $script:logoFrameCount -gt 0) { $frame = $script:logoFrames[$script:logoFrameIndex] }
        if ($frame -and $frame.Width -ne $script:logoW) { $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBilinear }

        if ($script:showSummary -and $script:doneAt) {
            $te = ([DateTime]::Now - $script:doneAt).TotalSeconds
            $fadeOut = 1.0 - [math]::Min(1.0, $te / 0.45)
            if ($frame -and $fadeOut -gt 0.02) {
                $cm = New-Object System.Drawing.Imaging.ColorMatrix
                $cm.Matrix33 = [single]$fadeOut
                $ia = New-Object System.Drawing.Imaging.ImageAttributes
                $ia.SetColorMatrix($cm)
                $g.DrawImage($frame, (New-Object System.Drawing.Rectangle($script:logoX, $script:logoY, $script:logoW, $script:logoH)), 0, 0, $frame.Width, $frame.Height, [System.Drawing.GraphicsUnit]::Pixel, $ia)
                $ia.Dispose()
            }
            $ok = ($script:errorCount -eq 0)
            if ($ok) { $col = [System.Drawing.Color]::FromArgb(46, 204, 113) } else { $col = [System.Drawing.Color]::FromArgb(255, 90, 90) }
            $q = [math]::Max(0.0, [math]::Min(1.0, ($te - 0.3) / 0.6))
            $ease = 1.0 - [math]::Pow(1.0 - $q, 3)
            $cx = $script:logoCX; $cy = $script:logoCY; $L = $script:logoW
            $pulse = 0.5 + 0.5 * [math]::Sin($te * 2.4)
            $disk = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb([int]((22 + 18 * $pulse) * $ease), $col.R, $col.G, $col.B))
            $rd = [single]($L * 0.34)
            $g.FillEllipse($disk, [single]($cx - $rd), [single]($cy - $rd), [single](2 * $rd), [single](2 * $rd)); $disk.Dispose()
            $glow = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(70, $col.R, $col.G, $col.B), [single]($L * 0.14))
            $main = New-Object System.Drawing.Pen($col, [single]($L * 0.065))
            foreach ($p in @($glow, $main)) { $p.StartCap = [System.Drawing.Drawing2D.LineCap]::Round; $p.EndCap = [System.Drawing.Drawing2D.LineCap]::Round; $p.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round }
            if ($ok) {
                $pts = [System.Drawing.PointF[]]@(
                    (New-Object System.Drawing.PointF([single]($cx - 0.17 * $L), [single]($cy + 0.01 * $L))),
                    (New-Object System.Drawing.PointF([single]($cx - 0.05 * $L), [single]($cy + 0.13 * $L))),
                    (New-Object System.Drawing.PointF([single]($cx + 0.19 * $L), [single]($cy - 0.12 * $L))))
                Draw-PartialPolyline $g $glow $pts $ease
                Draw-PartialPolyline $g $main $pts $ease
            } else {
                $d = 0.13 * $L
                $l1 = [System.Drawing.PointF[]]@((New-Object System.Drawing.PointF([single]($cx - $d), [single]($cy - $d))), (New-Object System.Drawing.PointF([single]($cx + $d), [single]($cy + $d))))
                $l2 = [System.Drawing.PointF[]]@((New-Object System.Drawing.PointF([single]($cx + $d), [single]($cy - $d))), (New-Object System.Drawing.PointF([single]($cx - $d), [single]($cy + $d))))
                foreach ($p in @($glow, $main)) {
                    Draw-PartialPolyline $g $p $l1 ([math]::Min(1.0, $ease * 2))
                    Draw-PartialPolyline $g $p $l2 ([math]::Max(0.0, $ease * 2 - 1))
                }
            }
            $glow.Dispose(); $main.Dispose()
        } elseif ($frame) {
            $g.DrawImage($frame, [single]$script:logoX, [single]$script:logoY, [single]$script:logoW, [single]$script:logoH)
        }
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::NearestNeighbor
    }

    # ---- status ----
    $statusBrush = New-Object System.Drawing.SolidBrush($script:statusColor)
    if ($script:showSummary -and $script:errorCount -eq 0) {
        Invoke-AnimatedDots $g $script:statusText $script:statusRect $script:fontStatus $statusBrush
    } else {
        $g.DrawString($script:statusText, $script:fontStatus, $statusBrush, $script:statusRect, $script:fmtCenter)
    }
    $statusBrush.Dispose()

    # ---- progress bar: track, gradient fill, moving shine, glowing head ----
    $bhh = [single][math]::Max(8, $script:barH - 4)
    $full = New-Object System.Drawing.RectangleF([single]$script:barX, [single]($script:barY + ($script:barH - $bhh) / 2), [single]$script:barW, $bhh)
    if ($full.Width -gt 0) {
        $rad = [single]($bhh / 2)
        $path = New-RoundRect $full $rad
        $g.FillPath($script:brushTrack, $path)
        $g.DrawPath($script:penTrack, $path)
        $path.Dispose()
        $ratio = [math]::Max(0.0, [math]::Min(1.0, $script:displayed))
        $fw = $full.Width * $ratio
        if ($fw -ge 1) {
            $fill = New-Object System.Drawing.RectangleF($full.X, $full.Y, [single][math]::Max($fw, $bhh), $full.Height)
            $path = New-RoundRect $fill $rad
            $grad = New-Object System.Drawing.Drawing2D.LinearGradientBrush((New-Object System.Drawing.RectangleF($full.X, $full.Y, $full.Width, $full.Height)), [System.Drawing.Color]::FromArgb(124, 77, 255), [System.Drawing.Color]::FromArgb(0, 229, 255), [System.Drawing.Drawing2D.LinearGradientMode]::Horizontal)
            $g.FillPath($grad, $path)
            $grad.Dispose()
            $st = ($tSec % 1.6) / 1.6
            $shW = [single](80 * $script:scale)
            $sxp = [single]($fill.X + $fill.Width * $st)
            $old = $g.Clip
            $g.SetClip($path)
            $sh = New-Object System.Drawing.Drawing2D.LinearGradientBrush((New-Object System.Drawing.RectangleF([single]($sxp - $shW / 2), $full.Y, $shW, $full.Height)), [System.Drawing.Color]::FromArgb(0, 255, 255, 255), [System.Drawing.Color]::FromArgb(80, 255, 255, 255), [System.Drawing.Drawing2D.LinearGradientMode]::Horizontal)
            $sh.SetSigmaBellShape(0.5)
            $g.FillRectangle($sh, [single]($sxp - $shW / 2), $full.Y, $shW, $full.Height)
            $sh.Dispose()
            $g.Clip = $old
            $old.Dispose()
            $path.Dispose()
            if ($ratio -lt 0.999) {
                $hx = [single]($fill.Right - $rad)
                $hy = [single]($full.Y + $rad)
                $hg = [single]($bhh * 0.95)
                $g.FillEllipse($script:brushHeadGlow, [single]($hx - $hg), [single]($hy - $hg), [single](2 * $hg), [single](2 * $hg))
                $hd = [single]($bhh * 0.30)
                $g.FillEllipse($script:brushWhite, [single]($hx - $hd), [single]($hy - $hd), [single](2 * $hd), [single](2 * $hd))
            }
        }
    }

    # ---- percent chip ----
    $chipRect = New-Object System.Drawing.RectangleF([single]$script:chipX, [single]$script:chipY, [single]$script:chipW, [single]$script:chipH)
    $chipPath = New-RoundRect $chipRect ([single]($script:chipH / 2))
    $g.FillPath($script:brushChip, $chipPath)
    $g.DrawPath($script:penChip, $chipPath)
    $chipPath.Dispose()
    $g.DrawString(('{0}%' -f [int][math]::Round($script:displayed * 100)), $script:fontPercent, $script:brushWhite, $chipRect, $script:fmtCenter)

    # ---- step / elapsed time while running, summary at the end ----
    $r1 = New-Object System.Drawing.RectangleF([single]$script:cardRect.X, [single]$script:summaryY, [single]$script:cardRect.Width, [single]$script:sumLineH)
    if ($script:showSummary) {
        $r2 = New-Object System.Drawing.RectangleF([single]$script:cardRect.X, [single]($script:summaryY + $script:sumLineH), [single]$script:cardRect.Width, [single]$script:sumLineH)
        $g.DrawString($script:summaryDuration, $script:fontSmall, $script:brushGray, $r1, $script:fmtCenter)
        $g.DrawString($script:summaryResult, $script:fontSmall, $script:brushGray, $r2, $script:fmtCenter)
    } else {
        $el = [DateTime]::Now - $script:startTime
        if ($el.TotalHours -ge 1) { $elT = '{0}:{1:00}:{2:00}' -f [int][math]::Floor($el.TotalHours), $el.Minutes, $el.Seconds }
        else { $elT = '{0:00}:{1:00}' -f $el.Minutes, $el.Seconds }
        $info = if ($script:statusCount -gt 0) { "STEP $($script:statusCount)   $([char]0x2022)   ELAPSED $elT" } else { "ELAPSED $elT" }
        $g.DrawString($info, $script:fontSmall, $script:brushDim, $r1, $script:fmtCenter)
    }
}

# ============================================================
# Window
# ============================================================
$script:brushHeadGlow = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(70, 0, 229, 255))
$script:brushChip = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(70, 60, 90, 200))
$script:penChip = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(170, 0, 229, 255), 1)
$script:penTrack = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(60, 120, 130, 170), 1)

$form = New-Object System.Windows.Forms.Form
$form.Text = 'LexBoosT OS'
$form.BackColor = [System.Drawing.Color]::Black
$form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::None
$form.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
$form.TopMost = $true
$form.ShowInTaskbar = $false
$form.ControlBox = $false
$form.KeyPreview = $false
$form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::None
$form.Bounds = $script:screen.Bounds

$form.Add_FormClosing({
    [System.Windows.Forms.Cursor]::Show()
    if (-not $script:allowClose) { $_.Cancel = $true }
})

$script:backdrop = New-Object System.Windows.Forms.Panel
$script:backdrop.Dock = [System.Windows.Forms.DockStyle]::Fill
try {
    $style = [System.Windows.Forms.ControlStyles]::AllPaintingInWmPaint -bor [System.Windows.Forms.ControlStyles]::UserPaint -bor [System.Windows.Forms.ControlStyles]::OptimizedDoubleBuffer -bor [System.Windows.Forms.ControlStyles]::ResizeRedraw
    $m = $script:backdrop.GetType().GetMethod('SetStyle', [System.Reflection.BindingFlags]::Instance -bor [System.Reflection.BindingFlags]::NonPublic)
    if ($m) { [void]$m.Invoke($script:backdrop, @($style, $true)) }
} catch { }

# Paint: copy the repainted part of the static layer (plain copy, no blending),
# then draw only the dynamic parts that this repaint touches.
$script:backdrop.Add_Paint({
    param($ctrl, $e)
    $g = $e.Graphics
    $clip = $e.ClipRectangle
    if ($clip.Width -lt 1 -or $clip.Height -lt 1) { return }
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::NearestNeighbor
    if ($script:staticLayer) {
        $g.CompositingMode = [System.Drawing.Drawing2D.CompositingMode]::SourceCopy
        $g.DrawImage($script:staticLayer, $clip, $clip, [System.Drawing.GraphicsUnit]::Pixel)
        $g.CompositingMode = [System.Drawing.Drawing2D.CompositingMode]::SourceOver
    } else {
        $g.Clear([System.Drawing.Color]::Black)
    }
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAlias
    if (-not $script:cardRect) { return }
    $tSec = ([DateTime]::Now - $script:startTime).TotalSeconds
    if ($clip.IntersectsWith($script:termDirtyRect)) { Draw-LogLines $g }
    if ($clip.IntersectsWith($script:cardDirty)) { Draw-CardDynamic $g $tSec }
})
$form.Controls.Add($script:backdrop)

# ============================================================
# Timers
#  - animation: 20 fps, repaints the card only
#  - log: every 500 ms, repaints the log panel only when a line came
#  - AME still running? checked every 2 s
# ============================================================
$script:animClock = [System.Diagnostics.Stopwatch]::StartNew()
$script:lastAnim = 0.0

$bgTimer = New-Object System.Windows.Forms.Timer
$bgTimer.Interval = 50
$bgTimer.Add_Tick({
    $now = $script:animClock.Elapsed.TotalSeconds
    $dt = [math]::Min(0.25, $now - $script:lastAnim)
    $script:lastAnim = $now

    if ($script:finished) {
        $script:displayed = 1.0
    } else {
        if ($script:statusCount -gt $script:progressMax) { $script:progressMax = $script:statusCount }
        $targetRatio = if ($script:progressMax -gt 0) { $script:statusCount / [double]$script:progressMax } else { 0 }
        $script:displayed += ($targetRatio - $script:displayed) * [math]::Min(1.0, $dt * 5.5)
        if ([math]::Abs($targetRatio - $script:displayed) -lt 0.003) { $script:displayed = $targetRatio }
    }

    if ($script:logoFrameCount -gt 1) {
        $script:logoElapsed += $dt
        $guard = 0
        while ($script:logoElapsed -ge $script:logoDelays[$script:logoFrameIndex] -and $guard -lt 200) {
            $script:logoElapsed -= $script:logoDelays[$script:logoFrameIndex]
            $script:logoFrameIndex = ($script:logoFrameIndex + 1) % $script:logoFrameCount
            $guard++
        }
    }
    # GIF frames are made transparent once, at the exact display size (no scaling per frame)
    if ($script:logoW -gt 0 -and $script:logoAnimImg -and $script:logoFrameCount -gt 0 -and -not $script:logoFrameProcessed[$script:logoFrameIndex]) {
        try {
            $script:logoAnimImg.SelectActiveFrame([System.Drawing.Imaging.FrameDimension]::Time, $script:logoFrameIndex)
            $fb = New-Object System.Drawing.Bitmap($script:logoAnimImg)
            $script:logoFrames[$script:logoFrameIndex] = [LogoHelper.Trans]::MakeTransparent($fb, $script:logoW)
            $fb.Dispose()
        } catch { }
        $script:logoFrameProcessed[$script:logoFrameIndex] = $true
    }

    $script:backdrop.Invalidate($script:cardDirty)
})

$script:procCheckTick = 0
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 500
$timer.Add_Tick({
    Update-FromLog

    if ($script:cmdFinished -or (Test-Path -LiteralPath $script:finishMarker)) {
        $script:finished = $true
    }

    if ($script:finished -and -not $script:summaryShown) {
        $script:summaryShown = $true
        $script:showSummary = $true
        $script:doneAt = Get-Date
        $script:titleText = 'Installation Complete'
        $script:headText = '- Thank you for using LexBoosT OS -'
        if ($script:errorCount -gt 0) {
            $script:statusText = "Completed with $($script:errorCount) error(s)"
            $script:statusColor = [System.Drawing.Color]::FromArgb(255, 90, 90)
            $script:ringA = [System.Drawing.Color]::FromArgb(220, 255, 90, 90)
            $script:ringB = [System.Drawing.Color]::FromArgb(170, 255, 150, 90)
        } else {
            $script:statusText = 'Completed successfully! Your device will reboot in a few seconds, please wait'
            $script:statusColor = [System.Drawing.Color]::White
            $script:ringA = [System.Drawing.Color]::FromArgb(220, 46, 204, 113)
            $script:ringB = [System.Drawing.Color]::FromArgb(170, 0, 229, 180)
        }
        $dur = (Get-Date) - $script:startTime
        $script:summaryDuration = "Duration: $(Format-Duration $dur)"
        $script:summaryResult = "Errors: $($script:errorCount)   |   Warnings: $($script:warningCount)"
        Layout   # new title / head line / status / ring colour: fit and draw them again
        $script:backdrop.Invalidate()
    }
    elseif (-not $script:finished -and $script:latestStatus) {
        $t = $script:latestStatus
        if ($t.Length -gt 72) { $t = $t.Substring(0, 72) + '...' }
        $script:statusText = $t
        $script:statusColor = [System.Drawing.Color]::White
        if ($t -ne $script:statusFitFor) { Update-StatusFont }
    }

    if ($script:termDirty) {
        $script:termDirty = $false
        $script:backdrop.Invalidate($script:termDirtyRect)
    }

    $script:procCheckTick++
    if ($script:procCheckTick -ge 4) {
        $script:procCheckTick = 0
        $running = @(Get-Process -Name $script:ameProcesses -ErrorAction SilentlyContinue)
        if ($running.Count -eq 0) { Close-Overlay }
    }
})

# ============================================================
# Start
# ============================================================
$form.Add_Shown({
    [System.Windows.Forms.Cursor]::Hide()
    $form.Activate()
    $timer.Start()
    $bgTimer.Start()
})
$form.Add_Resize({
    if ($form.ClientSize.Width -gt 0 -and $form.ClientSize.Height -gt 0) { Layout; $script:backdrop.Invalidate() }
})
Layout

[void]$form.ShowDialog()
