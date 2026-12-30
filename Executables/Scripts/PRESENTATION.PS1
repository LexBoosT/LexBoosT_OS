# First-logon presentation: copy the slideshow to ProgramData\LexBoosTOS and start it at each logon
# until the user ticks "do not show again" (the program then exits at once).
# Source of the exe: the LexBoosT_Presentation folder (build.cmd).
$ErrorActionPreference = 'Stop'

$source = Join-Path (Split-Path $PSScriptRoot -Parent) 'Presentation\LexBoosT_Presentation.exe'
$folder = Join-Path $env:ProgramData 'LexBoosTOS\Presentation'
$target = Join-Path $folder 'LexBoosT_Presentation.exe'

try {
    New-Item -ItemType Directory -Path $folder -Force | Out-Null
    # ProgramData lets standard users add files: they must not plant a DLL next to a program
    # that runs at every logon, administrators included. Users keep read and execute only.
    & icacls.exe $folder /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "icacls failed ($LASTEXITCODE)" }
    Copy-Item -LiteralPath $source -Destination $target -Force
    # A logon task starts sooner than a Run entry, which waits for Explorer. Group "Users", limited rights:
    # it runs in the session of whoever logs on. Priority 4 = normal (a task defaults to below normal).
    $task = @{
        TaskName  = 'LexBoosT Presentation'
        TaskPath  = '\LexBoosTOS\'
        Action    = New-ScheduledTaskAction -Execute $target
        Trigger   = New-ScheduledTaskTrigger -AtLogOn
        Principal = New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-545' -RunLevel Limited
        Settings  = New-ScheduledTaskSettingsSet -Priority 4 -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances Parallel
    }
    Register-ScheduledTask @task -Force | Out-Null
    Write-Host "[+] Presentation installed: $target"
} catch {
    Write-Host "[-] Presentation not installed: $($_.Exception.Message)"
}
