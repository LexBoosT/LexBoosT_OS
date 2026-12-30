$OutputEncoding = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

function Write-Log {
    param([string]$Status, [string]$Message)
    Write-Host "[$Status] $Message"
}

if (!([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole] "Administrator")) {
    Start-Process powershell -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -Verb RunAs
    exit
}

# Tous les profils utilisateur : comptes existants (ruches chargées par AME), session
# courante et profil Default (comptes créés plus tard). Repli : compte courant seul.
$userHivesModule = @((Join-Path $PSScriptRoot '..\LexBoosTOS\Scripts\Modules\UserHives.psm1'),
                     (Join-Path $env:SystemRoot 'LexBoosTOS\Scripts\Modules\UserHives.psm1')) |
                   Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if ($userHivesModule) {
    Import-Module $userHivesModule -Force -DisableNameChecking
    $userRoots = @(Get-UserHiveNames | ForEach-Object { "Registry::HKU\$_" })
} else {
    $userRoots = @('HKCU:')
}

foreach ($root in $userRoots) {
  try {
    # Vérifier et créer la clé pour le mode "Custom" des effets visuels
    $visualEffectsPath = "$root\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects"
    if (-not (Test-Path $visualEffectsPath)) {
        New-Item -Path $visualEffectsPath -Force | Out-Null
    }
    Set-ItemProperty -Path $visualEffectsPath -Name "VisualFXSetting" -Value 3 -Type DWord

    # Définir le masque binaire UserPreferencesMask pour activer les 6 options cochées (hors rectangle translucide)
    # 8 octets (Noverse minimal-visual-effects) : DWORD1 = 0x81031290 (bits 4/7/9/10/16/17/24/31),
    # DWORD2 = 0x00000010 (bits 2e dword, conforme aux enregistrements UI Noverse)
    # Masque calculé : 0x90,0x12,0x03,0x81 (inclut ListviewShadow, exclut SelectionTranslucent)
    Set-ItemProperty -Path "$root\Control Panel\Desktop" -Name "UserPreferencesMask" -Value ([byte[]](0x90, 0x12, 0x03, 0x81, 0x10, 0x00, 0x00, 0x00)) -Type Binary -Force

    # Appliquer les paramètres spécifiques
    Set-ItemProperty -Path "$root\Control Panel\Desktop\WindowMetrics" -Name "MinAnimate" -Value 0 -Type DWord
    Set-ItemProperty -Path "$root\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "TaskbarAnimations" -Value 0 -Type DWord
    Set-ItemProperty -Path "$root\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "ListviewShadow" -Value 0 -Type DWord

    # Forcer l'activation du rectangle de sélection translucide (problème potentiel avec le masque)
    Set-ItemProperty -Path "$root\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "SelectionTranslucent" -Value 1 -Type DWord -Force

    # Désactiver le watermark de version
    Set-ItemProperty -Path "$root\Control Panel\Desktop" -Name "PaintDesktopVersion" -Value 0 -Type DWord

    # Désactiver la transparence des fenêtres (acrylic, menus, barres de titre, UWP)
    # 0 = transparence désactivée — gain de perf sur les GPU modestes + moins de bruit visuel
    $transparencyPath = "$root\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"
    if (-not (Test-Path $transparencyPath)) {
        New-Item -Path $transparencyPath -Force | Out-Null
    }
    Set-ItemProperty -Path $transparencyPath -Name "EnableTransparency" -Value 0 -Type DWord -Force
    # Sentinel pour la build >= 22621 : ActiveTransparency désactive aussi l'effet de flou
    Set-ItemProperty -Path $transparencyPath -Name "ActiveTransparency" -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
    Write-Log '+' "Window transparency disabled"

    # Vider le cache des paramètres visuels
    Remove-Item -Path "$root\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects\Settings" -Force -ErrorAction SilentlyContinue
  } catch { Write-Log '-' "Visual settings failed for ${root}: $_" }
}
if ($userHivesModule) { Dismount-UserHives }

# Forcer l'application des paramètres système
RUNDLL32.EXE user32.dll, UpdatePerUserSystemParameters

Write-Log '+' "LexBoosT Visual Performance Configuration Success"
# Exit cleanly
exit 0
