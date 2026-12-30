#Requires -RunAsAdministrator

# Disable Windows telemetry scheduled tasks
$tasks = @(
    "Microsoft\Windows\Autochk\Proxy",
    "Microsoft\Windows\Customer Experience Improvement Program\Consolidator",
    "Microsoft\Windows\Customer Experience Improvement Program\UsbCeip",
    "Microsoft\Windows\DiskDiagnostic\Microsoft-Windows-DiskDiagnosticDataCollector",
    "Microsoft\Windows\Feedback\Siuf\DmClient",
    "Microsoft\Windows\Maps\MapsUpdateTask",
    "Microsoft\Windows\Maps\MapsToastTask"
)

foreach ($task in $tasks) {
    # Get-ScheduledTask needs the folder (TaskPath) and the leaf name separately.
    $i = $task.LastIndexOf('\')
    $st = Get-ScheduledTask -TaskPath ('\' + $task.Substring(0, $i + 1)) -TaskName $task.Substring($i + 1) -ErrorAction SilentlyContinue
    if (-not $st) {
        # Not installed on this machine, or
        # already deleted by Configuration\Tasks\packages\tasks.yml (CEIP tasks).
        Write-Host "Not present: $task"
        continue
    }
    try {
        $st | Disable-ScheduledTask -ErrorAction Stop | Out-Null
        Write-Host "Disabled: $task"
    }
    catch {
        Write-Host "Failed to disable: $task ($($_.Exception.Message))"
    }
}
