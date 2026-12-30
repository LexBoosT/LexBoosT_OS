$ErrorActionPreference = "Continue"

Add-Type @'
using System;
using System.Runtime.InteropServices;
public class FileOps {
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern bool MoveFileEx(string lpExistingFileName, string lpNewFileName, uint dwFlags);
    public const uint MOVEFILE_REPLACE_EXISTING = 0x1;
    public const uint MOVEFILE_DELAY_UNTIL_REBOOT = 0x4;
}
'@

function Write-Log {
    param([string]$Status, [string]$Message)
    Write-Host "[$Status] $Message"
}

function Move-FileAtReboot {
    param([string]$Source, [string]$Dest)
    $flags = [FileOps]::MOVEFILE_REPLACE_EXISTING -bor [FileOps]::MOVEFILE_DELAY_UNTIL_REBOOT
    [FileOps]::MoveFileEx($Source, $Dest, $flags)
}

function Remove-FileAtReboot {
    param([string]$Path)
    # [NullString]: PowerShell would pass $null to a string parameter as "" (a rename to an empty
    # name), MoveFileEx needs a real NULL to mean "delete".
    [FileOps]::MoveFileEx($Path, [NullString]::Value, [FileOps]::MOVEFILE_DELAY_UNTIL_REBOOT)
}

# Replaces a DLL that Explorer (or any process) may have loaded: shell.dll, ExplorerBlurMica.dll.
# A loaded DLL cannot be overwritten, and unregistering it does not unload it from Explorer, so
# "unregister, copy, register" still hits the lock. A loaded DLL CAN be renamed on NTFS: the
# old file is moved aside (processes keep running on it), the new file takes the original name
# right away, and the old copy is deleted at the next reboot. The COM registration points to the
# path, which does not change, so it stays valid the whole time.
function Update-InUseFile {
    param([string]$Source, [string]$Dest)
    if (-not (Test-Path -LiteralPath $Source)) { return }
    $leaf = Split-Path $Dest -Leaf
    if ((Test-Path -LiteralPath $Dest) -and
        (Get-FileHash -LiteralPath $Source).Hash -eq (Get-FileHash -LiteralPath $Dest).Hash) {
        Write-Log '+' "Up to date: $leaf"
        return
    }
    try {
        Copy-Item -LiteralPath $Source -Destination $Dest -Force -ErrorAction Stop
        Write-Log '+' "Copied: $leaf"
        return
    } catch { }
    $old = "$Dest.$(Get-Date -Format 'yyyyMMddHHmmss').LexBoosT_old"
    try {
        [System.IO.File]::Move($Dest, $old)
    } catch {
        Write-Log '-' "In use and cannot be moved aside, scheduling replace at reboot: $leaf"
        $rebootName = "$Dest.LexBoosT_new"
        Copy-Item -LiteralPath $Source -Destination $rebootName -Force -ErrorAction SilentlyContinue
        if (-not (Move-FileAtReboot -Source $rebootName -Dest $Dest)) { Write-Log '-' "Could not schedule the replace of $leaf" }
        return
    }
    try {
        Copy-Item -LiteralPath $Source -Destination $Dest -Force -ErrorAction Stop
    } catch {
        [System.IO.File]::Move($old, $Dest)   # put the working version back
        Write-Log '-' "Copy failed, previous $leaf kept: $($_.Exception.Message)"
        return
    }
    if (-not (Remove-FileAtReboot -Path $old)) { Write-Log '-' "Old copy left in place: $(Split-Path $old -Leaf)" }
    Write-Log '+' "Replaced while in use: $leaf (the running Explorer keeps the old version until it restarts)"
}

function Test-Laptop {
    # Single source of truth written by DETECT-DEVICE-PROFILE.PS1 (runs earlier in setup.yml)
    $lexProfile = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\LexBoosTOS' -Name 'IsLaptop' -ErrorAction SilentlyContinue).IsLaptop
    if ($null -ne $lexProfile) { return ([int]$lexProfile -eq 1) }
    $isLaptop = $false
    $mobileChassisTypes = @(8, 9, 10, 11, 12, 13, 14, 18, 21, 30, 31, 32)

    try {
        $chassis = Get-CimInstance -ClassName Win32_SystemEnclosure -ErrorAction Stop
        if ($chassis.ChassisTypes | Where-Object { $_ -in $mobileChassisTypes }) {
            $isLaptop = $true
        }
    } catch {
        Write-Verbose "Unable to read chassis type: $($_.Exception.Message)"
    }

    if (-not $isLaptop) {
        try {
            $computerSystem = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop
            if ($computerSystem.PCSystemType -eq 2 -or $computerSystem.PCSystemTypeEx -in @(2, 8)) {
                $isLaptop = $true
            }
        } catch {
            Write-Verbose "Unable to read PC system type: $($_.Exception.Message)"
        }
    }

    if (-not $isLaptop) {
        try {
            if (Get-CimInstance -ClassName Win32_Battery -ErrorAction Stop) {
                $isLaptop = $true
            }
        } catch {
            Write-Verbose "Unable to read battery presence: $($_.Exception.Message)"
        }
    }

    return $isLaptop
}

function Copy-GpuProfileVariant {
    param(
        [Parameter(Mandatory = $true)]
        [string]$GpuToolsPath
    )

    if (-not (Test-Path -LiteralPath $GpuToolsPath)) {
        Write-Log '-' "GPU tools folder not found: $GpuToolsPath"
        return
    }

    $profileVariant = if (Test-Laptop) { "Laptop" } else { "Desktop" }
    Write-Log '+' "Using $profileVariant NVIDIA profile variant"

    $profilePairs = @(
        @{ Source = "Profiles\$profileVariant\Lex_Profile.nip"; Target = "Lex_Profile.nip" },
        @{ Source = "Profiles\$profileVariant\Lex_Profile_GSYNC.nip"; Target = "Lex_Profile_GSYNC.nip" }
    )

    foreach ($profilePair in $profilePairs) {
        $source = Join-Path -Path $GpuToolsPath -ChildPath $profilePair.Source
        $target = Join-Path -Path $GpuToolsPath -ChildPath $profilePair.Target

        if (Test-Path -LiteralPath $source) {
            Copy-Item -LiteralPath $source -Destination $target -Force
        } else {
            Write-Log '-' "$($profilePair.Target) variant not found for $profileVariant"
        }
    }
}

$scriptDir = Split-Path -Parent $PSCommandPath
$executablesDir = Split-Path -Parent $scriptDir
$sourcePath = Join-Path -Path $executablesDir -ChildPath "LexBoosTOS"
$destPath = Join-Path -Path $env:SystemRoot -ChildPath "LexBoosTOS"

if (-not (Test-Path -LiteralPath $destPath)) {
    New-Item -ItemType Directory -Path $destPath -Force | Out-Null
}

if (Test-Path -LiteralPath $sourcePath) {
    $blurMica = Join-Path $destPath "Utilities\SystemTools\ExplorerBlurMica.dll"
    $wasBlurMicaLocked = $false
    if (Test-Path $blurMica) {
        try {
            $fs = [System.IO.File]::Open($blurMica, 'Open', 'ReadWrite', 'None')
            $fs.Close()
        } catch {
            $wasBlurMicaLocked = $true
        }
    }

    $shellDll = Join-Path $destPath "Utilities\NilesoftShell\Lex_Nilesoft_Shell\shell.dll"
    $wasShellLocked = $false
    if (Test-Path $shellDll) {
        try {
            $fs = [System.IO.File]::Open($shellDll, 'Open', 'ReadWrite', 'None')
            $fs.Close()
        } catch {
            $wasShellLocked = $true
        }
    }

    # No unregister before the copy: it does not release the lock (Explorer keeps the DLL loaded)
    # and would leave the shell extension unregistered if the script stopped half way.

    $shellSrc = Join-Path $sourcePath 'Utilities\NilesoftShell\Lex_Nilesoft_Shell\shell.dll'
    $shellDst = Join-Path $destPath 'Utilities\NilesoftShell\Lex_Nilesoft_Shell\shell.dll'
    $blurSrc = Join-Path $sourcePath 'Utilities\SystemTools\ExplorerBlurMica.dll'
    $blurDst = Join-Path $destPath 'Utilities\SystemTools\ExplorerBlurMica.dll'

    $timerXmlDst = Join-Path $destPath 'Utilities\TimerResolution\Force Timer Resolution.xml'
    $robocopyArgs = @($sourcePath, $destPath, '/E', '/PURGE', '/IM', '/IT', '/NP', '/NFL', '/NDL', '/R:3', '/W:2',
                      '/XF', 'shell.dll', 'ExplorerBlurMica.dll', '*.LexBoosT_old', '*.LexBoosT_new')
    if (Test-Path -LiteralPath $timerXmlDst) {
        $robocopyArgs += 'Force Timer Resolution.xml'
        Write-Log '+' 'Preserving existing Force Timer Resolution.xml'
    }
    # /PURGE must never delete the post-update guard state (pre-install snapshot, managed
    # items): it lives in <dest>\Guardian, which has no counterpart in the source. Excluded
    # by full path, so the Scripts\Guardian source folder is still copied.
    $robocopyArgs += @('/XD', 'Logs', 'Backup', 'Games', (Join-Path $destPath 'Guardian'))
    & robocopy @robocopyArgs

    # Upgrade the preserved Force Timer Resolution.xml: keep the user's resolution
    # (Arguments, set by the INSTALLSOFTS benchmark) but take the new task settings
    # (laptop: runs on AC only, restarts when the charger is plugged in). If the task is
    # registered, re-register it from the updated XML.
    $timerXmlSrc = Join-Path $sourcePath 'Utilities\TimerResolution\Force Timer Resolution.xml'
    if ((Test-Path -LiteralPath $timerXmlDst) -and (Test-Path -LiteralPath $timerXmlSrc)) {
        try {
            [xml]$oldTimerXml = Get-Content -LiteralPath $timerXmlDst -Raw
            [xml]$newTimerXml = Get-Content -LiteralPath $timerXmlSrc -Raw
            $tns = @{ t = 'http://schemas.microsoft.com/windows/2004/02/mit/task' }
            $oldArgs = (Select-Xml -Xml $oldTimerXml -XPath '//t:Exec/t:Arguments' -Namespace $tns).Node.InnerText
            if ($oldArgs) { (Select-Xml -Xml $newTimerXml -XPath '//t:Exec/t:Arguments' -Namespace $tns).Node.InnerText = $oldArgs }
            $newTimerXml.Save($timerXmlDst)
            Write-Log '+' "Force Timer Resolution.xml updated (resolution kept: $oldArgs)"
            $timerTaskQuery = schtasks /Query /TN 'Force Timer Resolution' 2>$null
            if ($timerTaskQuery) {
                schtasks /Create /TN 'Force Timer Resolution' /XML "$timerXmlDst" /F 2>$null | Out-Null
                Write-Log '+' 'Force Timer Resolution task re-registered with the new settings'
            }
        } catch {
            Write-Log '-' "Could not update Force Timer Resolution.xml: $_"
        }
    }

    Update-InUseFile -Source $shellSrc -Dest $shellDst
    Update-InUseFile -Source $blurSrc  -Dest $blurDst

    Copy-GpuProfileVariant -GpuToolsPath (Join-Path -Path $destPath -ChildPath "Utilities\GPU_Tools")

    if ($wasBlurMicaLocked) {
        $blurDll = Join-Path $destPath 'Utilities\SystemTools\ExplorerBlurMica.dll'
        if (Test-Path $blurDll) { regsvr32 /s "$blurDll" }
    }

    if ($wasShellLocked) {
        $shellExe = Join-Path $destPath "Utilities\NilesoftShell\Lex_Nilesoft_Shell\shell.exe"
        if (Test-Path $shellExe) {
            Start-Process -FilePath $shellExe -ArgumentList "-register" -Wait -WindowStyle Hidden
        }
    }

    Write-Log '+' 'Done'
} else {
    Write-Log '-' "LexBoosTOS folder not found: $sourcePath"
}

# Exit cleanly
exit 0
