#Requires -Version 5.1

function Write-Log {
    param([string]$Status, [string]$Message)
    Write-Host "[$Status] $Message"
}

$isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Log '-' 'This script must be run as Administrator!'
    exit
}

$sourceFile = Join-Path $PSScriptRoot '..\winver.exe'
$targetPath = "$env:SystemRoot\System32\winver.exe"
$targetBak  = "$env:SystemRoot\System32\winver.exe.bak"

$resolved = Resolve-Path $sourceFile -ErrorAction SilentlyContinue
if (-not $resolved) {
    Write-Log '-' "winver.exe not found at: $([IO.Path]::GetFullPath($sourceFile)) (step skipped)"
    exit
}
$sourceFile = $resolved

Write-Log '+' "Source file   : $sourceFile"
Write-Log '+' "Destination   : $targetPath"
Write-Host ''

if (Test-Path $targetPath) {
    Write-Log '+' "Creating backup -> $targetBak"
    Copy-Item -Path $targetPath -Destination $targetBak -Force
    Write-Log '+' 'Backup OK'
}

Write-Log '+' 'Replacing file...'

try {
    # winver.exe in System32 is owned by TrustedInstaller. Use MinSudo to take ownership + copy.
    $minSudo = Join-Path $env:SystemRoot 'LexBoosTOS\Utilities\MinSudo.exe'
    if (Test-Path $minSudo) {
        $tiCmd = "takeown /F `"$targetPath`" >nul 2>&1 & icacls `"$targetPath`" /grant *S-1-5-32-544:(F) /C >nul 2>&1 & copy /Y `"$sourceFile`" `"$targetPath`""
        $proc = Start-Process -FilePath $minSudo -ArgumentList "--NoLogo --TrustedInstaller --Privileged cmd.exe /c `"$tiCmd`"" -Wait -PassThru -WindowStyle Hidden
        if ($proc.ExitCode -ne 0) { throw "MinSudo copy exit $($proc.ExitCode)" }
    } else {
        takeown /F $targetPath | Out-Null
        icacls $targetPath /grant '*S-1-5-32-544:(F)' /C | Out-Null
        Copy-Item -Path $sourceFile -Destination $targetPath -Force -ErrorAction Stop
    }

    Write-Log '+' 'Replacement completed successfully!'

    $oldSize = if (Test-Path $targetBak) { (Get-Item $targetBak).Length } else { 'unknown' }
    $newSize = (Get-Item $targetPath).Length
    Write-Log '+' "Original size : $oldSize bytes"
    Write-Log '+' "New size      : $newSize bytes"
}
catch {
    Write-Log '-' 'Replacement FAILED!'
    Write-Log '-' "$($_.Exception.Message)"
}

exit 0
