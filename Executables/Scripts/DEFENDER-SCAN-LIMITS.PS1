#Requires -RunAsAdministrator
#Requires -Version 5.1

<#
.SYNOPSIS
    Limits the CPU used by Microsoft Defender scans, on new installs and upgrades.
.DESCRIPTION
    Real-time protection, behavior monitoring and exclusions are not touched.
    Source: https://learn.microsoft.com/en-us/powershell/module/defender/set-mppreference
    Each preference is set alone, so one that this Defender version does not know does not
    block the others. It is then read back: tamper protection or a policy can refuse a
    change without an error. Everything skipped is logged.
#>

function Write-Log {
    param([string]$Status, [string]$Message)
    Write-Host "[$Status] $Message"
}

$setCommand = Get-Command Set-MpPreference -ErrorAction SilentlyContinue
if (-not $setCommand -or (Get-Service WinDefend -ErrorAction SilentlyContinue).Status -ne 'Running') {
    Write-Log '-' 'Defender is not installed or not running: scan limits skipped'
    exit 0
}

$preferences = [ordered]@{
    ScanAvgCPULoadFactor          = 20      # CPU limit of scans, in % (Windows default: 50)
    EnableLowCpuPriority          = $true   # low CPU priority for scheduled scans
    DisableCpuThrottleOnIdleScans = $false  # the CPU limit also applies to idle scans
    ThrottleForScheduledScanOnly  = $false  # the CPU limit also applies to custom scans
}

foreach ($name in $preferences.Keys) {
    $wanted = $preferences[$name]
    if (-not $setCommand.Parameters.ContainsKey($name)) {
        Write-Log '-' "$name skipped: unknown to this Defender version"
        continue
    }
    try {
        $arguments = @{ $name = $wanted; ErrorAction = 'Stop' }
        Set-MpPreference @arguments
        $current = (Get-MpPreference -ErrorAction Stop).$name
        if ($current -eq $wanted) {
            Write-Log '+' "$name = $wanted"
        } else {
            Write-Log '-' "$name skipped: still '$current' (tamper protection or policy)"
        }
    } catch {
        Write-Log '-' "$name skipped: $($_.Exception.Message)"
    }
}
exit 0
