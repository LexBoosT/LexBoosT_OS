function Write-Log {
    param([string]$Status, [string]$Message)
    Write-Host "[$Status] $Message"
}

# Activate and start planned tasks
$ngenTasks = Get-ScheduledTask -TaskPath "\Microsoft\Windows\.NET Framework\" -ErrorAction SilentlyContinue
if ($ngenTasks) {
    $ngenTasks | ForEach-Object {
        if ($_.State -eq "Disabled") {
            Enable-ScheduledTask -TaskName $_.TaskName -TaskPath $_.TaskPath
        }
        Start-ScheduledTask -TaskName $_.TaskName -TaskPath $_.TaskPath
    }
}

$systemLive = Join-Path $env:windir 'System32\systemlive'
try {
    New-Item -Path $systemLive -ItemType File -Force -ErrorAction Stop | Out-Null
} catch {
    Start-Process PowerShell -Verb RunAs -Wait -ArgumentList "-Command `"New-Item -Path '$systemLive' -ItemType File -Force`""
}

# Compile everything .NET Framework has queued (installer / update leftovers), 64-bit and
# 32-bit: .NET apps (and PowerShell) start faster on first launch.
foreach ($fw in @("$env:windir\Microsoft.NET\Framework64\v4.0.30319\ngen.exe", "$env:windir\Microsoft.NET\Framework\v4.0.30319\ngen.exe")) {
    if (Test-Path $fw) {
        Write-Log '+' "Running '$fw executeQueuedItems'"
        & $fw executeQueuedItems /nologo /silent | Out-Null
    }
}

# Credits to https://stackoverflow.com/users/9898643/theo
$env:PATH = [Runtime.InteropServices.RuntimeEnvironment]::GetRuntimeDirectory()
[AppDomain]::CurrentDomain.GetAssemblies() | ForEach-Object {
    $path = $_.Location
    if ($path) {
        $name = Split-Path $path -Leaf
        Write-Log '+' "Running NGEN on '$name'"
        ngen.exe install $path /nologo
    }
}
# Exit cleanly
exit 0
