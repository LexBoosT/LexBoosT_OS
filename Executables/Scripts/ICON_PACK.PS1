# Registers the sign-in task that applies the LexBoosT icon pack (all users, present and future).
# Explorer is not restarted here: the pack is applied at the first sign-in, after the restart that ends the installation.
# LexIconTheme.exe does the work, the same way as LexBoosT Tweaks & Tools; the user can change the pack
# or go back to the Windows icons there. No Windows file is changed.
param(
    [string]$Root = (Join-Path $env:SystemRoot 'LexBoosTOS\Scripts\Programs\Native\IconTheme'),
    [string]$Pack = 'LexBoosT'
)

function Write-Log {
    param([string]$Status, [string]$Message)
    Write-Host "[$Status] $Message"
}

$exe = Join-Path $Root 'LexIconTheme.exe'
$packDir = Join-Path $Root "Packs\$Pack"
if (-not (Test-Path -LiteralPath $exe) -or -not (Test-Path -LiteralPath (Join-Path $packDir 'theme.ini'))) {
    Write-Log '-' "Icon pack not found: $packDir"
    exit 1
}

# No choice saved = default pack at the next sign-in (a choice left by an earlier use of LexBoosT Tweaks & Tools would win).
Remove-Item -LiteralPath (Join-Path $env:LOCALAPPDATA 'LexBoosT\InstallSofts\IconTheme\IconTheme.ini') -Force -ErrorAction SilentlyContinue

$p = Start-Process -FilePath $exe -ArgumentList "--startup `"$packDir`"" -PassThru
$null = $p.Handle   # keeps ExitCode readable
if (-not $p.WaitForExit(30000)) {
    Write-Log '-' 'The sign-in task was not registered in 30 s'
    exit 1
}
if ($p.ExitCode -ne 0) {
    Write-Log '-' "The sign-in task was not registered (exit $($p.ExitCode)), see %LOCALAPPDATA%\LexBoosT\InstallSofts\IconTheme\LexIconTheme.log"
    exit 1
}
Write-Log '+' "Icon pack $Pack ready for the next sign-in"
exit 0
