<#
 add-to-path.ps1 - Ajoute un dossier au PATH utilisateur ou système (remplace setx).
 Pourquoi : "setx PATH %PATH%;x" écrit le PATH fusionné (système + utilisateur), tronque à
 1024 caractères et remplace les %VARIABLES% par leur valeur. Ce script :
   - lit uniquement la valeur brute du scope ciblé (les %VARIABLES% sont conservées) ;
   - n'ajoute rien si le dossier est déjà présent (comparaison insensible à la casse) ;
   - n'a pas de limite de 1024 caractères ;
   - sauvegarde l'ancienne valeur dans %LOCALAPPDATA%\LexBoosTOS\PathBackup ;
   - écrit en REG_EXPAND_SZ puis diffuse WM_SETTINGCHANGE (nouveaux terminaux à jour).
 Usage : add-to-path.ps1 -Path <dossier> [-Scope User|Machine] [-Quiet] [-WhatIf]
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][string]$Path,
    [ValidateSet('User', 'Machine')][string]$Scope = 'User',
    [switch]$Quiet
)
$ErrorActionPreference = 'Stop'

function Show-Result([string]$Message, [string]$Icon = 'Information') {
    if ($Quiet) { Write-Output $Message; return }
    Add-Type -AssemblyName PresentationFramework
    [void][System.Windows.MessageBox]::Show($Message, 'Ajouter au PATH', 'OK', $Icon)
}

function Get-NormalizedEntry([string]$Entry) {
    [Environment]::ExpandEnvironmentVariables($Entry.Trim()).TrimEnd('\').ToLowerInvariant()
}

try {
    $dir = [IO.Path]::GetFullPath($Path.Trim().Trim('"')).TrimEnd('\')
    if ($dir -match '^[A-Za-z]:$') { $dir += '\' }
    if ($dir.Contains(';')) { throw "Chemin invalide (contient ';') :`n$dir" }
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { throw "Dossier introuvable :`n$dir" }

    if ($Scope -eq 'Machine') {
        $principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
        if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
            throw 'Droits administrateur requis pour modifier le PATH système.'
        }
        $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Control\Session Manager\Environment', $true)
    }
    else {
        $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Environment')
    }

    try {
        $raw = [string]$key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        $entries = @($raw -split ';' | Where-Object { $_.Trim() })
        $target = Get-NormalizedEntry $dir

        if (@($entries | Where-Object { (Get-NormalizedEntry $_) -eq $target }).Count -gt 0) {
            Show-Result "Déjà présent dans le PATH $Scope :`n$dir"
            return
        }

        $newValue = (@($entries) + $dir) -join ';'
        if ($PSCmdlet.ShouldProcess("PATH $Scope", "Ajouter $dir")) {
            $backupDir = Join-Path $env:LOCALAPPDATA 'LexBoosTOS\PathBackup'
            New-Item -ItemType Directory -Force -Path $backupDir | Out-Null
            $backupFile = Join-Path $backupDir ('PATH-{0}-{1:yyyyMMdd-HHmmss}.txt' -f $Scope, (Get-Date))
            Set-Content -LiteralPath $backupFile -Value $raw -Encoding UTF8

            $key.SetValue('Path', $newValue, [Microsoft.Win32.RegistryValueKind]::ExpandString)

            Add-Type -Namespace LexBoosT -Name NativeEnv -MemberDefinition @'
[DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, UIntPtr wParam, string lParam, uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);
'@
            $res = [UIntPtr]::Zero
            # HWND_BROADCAST, WM_SETTINGCHANGE, SMTO_ABORTIFHUNG, 5 s
            [void][LexBoosT.NativeEnv]::SendMessageTimeout([IntPtr]0xffff, 0x1A, [UIntPtr]::Zero, 'Environment', 2, 5000, [ref]$res)

            Show-Result "Ajouté au PATH $Scope :`n$dir`n`nAncienne valeur sauvegardée :`n$backupFile`n`nOuvrez un nouveau terminal pour en profiter."
        }
    }
    finally { $key.Close() }
}
catch {
    Show-Result $_.Exception.Message 'Error'
    exit 1
}
