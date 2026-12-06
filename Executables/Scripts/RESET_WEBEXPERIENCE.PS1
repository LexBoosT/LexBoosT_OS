$ErrorActionPreference = 'Continue'

function Write-Log {
    param([string]$Status, [string]$Message)
    Write-Host "[$Status] $Message"
}

# Exit codes: 0 = skip or success, 1 = query or reset threw.
try {
    $pkg = Get-AppxPackage -Name MicrosoftWindows.Client.WebExperience -ErrorAction Stop
} catch {
    Write-Log '-' "WebExperience query failed: $($_.Exception.Message)"
    exit 1
}
if (-not $pkg) {
    Write-Log '-' 'WebExperience package not present - nothing to reset.'
    exit 0
}

Write-Log '+' 'Resetting WebExperience widget package...'
try {
    $pkg | Reset-AppxPackage -ErrorAction Stop | Out-Null
    Write-Log '+' 'WebExperience reset command completed'
    exit 0
} catch {
    Write-Log '-' "WebExperience reset failed: $($_.Exception.Message)"
    exit 1
}