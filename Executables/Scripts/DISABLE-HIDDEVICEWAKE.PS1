#Requires -RunAsAdministrator

function Write-Log {
    param([string]$Status, [string]$Message)
    Write-Host "[$Status] $Message"
}

# Disable wake for keyboard and mouse devices.
#
# The wake-armed list comes from `powercfg -devicequery wake_armed` (friendly
# names, localized), so matching it against 'Keyboard|Mouse|HID' is unreliable:
# it misses localized names and can catch a non-keyboard HID device (a touch
# screen, a gamepad...). Scope is therefore limited to the PnP classes Keyboard
# and Mouse, which cover real input devices only. Duplicate friendly names are
# skipped to avoid acting on the wrong instance.
#
# powercfg -devicedisablewake accepts the instance ID as well as the friendly
# name; the instance ID is the stable identifier.
$targetDevices = @(Get-PnpDevice -Class 'Keyboard' -PresentOnly -ErrorAction SilentlyContinue) +
                 @(Get-PnpDevice -Class 'Mouse'    -PresentOnly -ErrorAction SilentlyContinue)
if (-not $targetDevices) {
    Write-Log '-' 'No keyboard/mouse devices found - nothing to do.'
    exit 0
}

$armedRaw = @(powercfg -devicequery wake_armed 2>$null)
if ($LASTEXITCODE -ne 0) {
    Write-Log '-' "powercfg -devicequery wake_armed failed (exit=$LASTEXITCODE) - wake state unknown, nothing changed."
    exit 0
}
$armedLines = @($armedRaw | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$disabled = 0
foreach ($dev in $targetDevices) {
    $friendly = $dev.FriendlyName
    # Only touch devices that are actually wake-armed (match by friendly name,
    # case-insensitive) — no need to re-arm everything else.
    if ($armedLines -notcontains $friendly) { continue }
    if (@($targetDevices | Where-Object { $_.FriendlyName -eq $friendly }).Count -gt 1) {
        Write-Log '-' "Ambiguous name, skipping: $friendly"
        continue
    }

    # Prefer the instance ID: it is language-neutral and unambiguous.
    $target = $dev.InstanceId
    powercfg -devicedisablewake $target 2>$null
    if ($LASTEXITCODE -ne 0) {
        # Fallback to the friendly name (some builds only accept it).
        powercfg -devicedisablewake $friendly 2>$null
    }
    if ($LASTEXITCODE -eq 0) {
        $disabled++
        Write-Log '+' "Wake disabled: $friendly"
    }
}

# Verify: query wake_armed again and report which target devices are still armed.
# A failed query (non-zero exit) means "could not verify", not "none armed".
$armedAfterRaw = @(powercfg -devicequery wake_armed 2>$null)
$queryExit = $LASTEXITCODE
if ($queryExit -ne 0) {
    Write-Log '-' "Could not verify wake state: powercfg -devicequery wake_armed exit=$queryExit"
} else {
    $armedAfter = @($armedAfterRaw | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $stillArmed = @($targetDevices | Where-Object { $armedAfter -contains $_.FriendlyName } |
        ForEach-Object { $_.FriendlyName } | Sort-Object -Unique)
    if ($stillArmed.Count -gt 0) {
        Write-Log '-' "Still wake-armed after the pass: $($stillArmed -join ', ')"
    } else {
        Write-Log '+' 'No keyboard/mouse device remains wake-armed.'
    }
}

Write-Log '+' "Keyboard/mouse wake disabled ($disabled device(s))."
exit 0