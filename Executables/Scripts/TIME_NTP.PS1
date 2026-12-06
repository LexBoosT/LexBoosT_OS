#Requires -Version 5.1

[CmdletBinding()]
param()

$ErrorActionPreference = 'Continue'

function Write-Log {
    param([string]$Status, [string]$Message)
    Write-Host "[$Status] $Message"
}

Write-Host '============================================'
Write-Host '       Time & NTP Configuration'
Write-Host '============================================'

# Deployment policy: service/config errors = real failure (exit 1).
# Unreachable time peer = "configured, not synchronized" (exit 0 with warning).
$failed     = $false
$syncFailed = $false

Write-Log '+' 'Starting w32time service...'
try {
    Start-Service -Name w32time -ErrorAction Stop
    Write-Log '+' 'w32time started'
} catch {
    Write-Log '-' "w32time start failed: $($_.Exception.Message)"
    $failed = $true
}

Write-Log '+' 'Configuring NTP peers...'
w32tm /config /syncfromflags:manual /manualpeerlist:"0.pool.ntp.org 1.pool.ntp.org 2.pool.ntp.org 3.pool.ntp.org" 2>&1 | Out-Null
if ($LASTEXITCODE -ne 0) {
    Write-Log '-' 'w32tm /config failed'
    $failed = $true
} else {
    Write-Log '+' 'NTP peers configured'
}

Write-Log '+' 'Updating w32tm config...'
w32tm /config /update 2>&1 | Out-Null
if ($LASTEXITCODE -ne 0) {
    Write-Log '-' 'w32tm /config /update failed'
    $failed = $true
} else {
    Write-Log '+' 'w32tm config updated'
}

Write-Log '+' 'Resyncing time...'
w32tm /resync 2>&1 | Out-Null
if ($LASTEXITCODE -ne 0) {
    Write-Log '-' 'w32tm /resync failed (trying rediscover)...'
    w32tm /resync /rediscover 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Write-Log '-' 'Time peer unreachable - NTP configured, not synchronized (offline deployment OK).'
        $syncFailed = $true
    } else {
        Write-Log '+' 'Time synced successfully (rediscover)'
    }
} else {
    Write-Log '+' 'Time synced successfully'
}

Write-Host '============================================'
Write-Host '       Done!'
Write-Host '============================================'

if ($failed) {
    Write-Log '-' 'Time & NTP configuration finished with errors.'
    exit 1
}
if ($syncFailed) {
    Write-Log '-' 'Done with warning: configured, not synchronized.'
}
exit 0