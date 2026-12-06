Add-Type -AssemblyName System.Drawing

$pictureDir = Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'Microsoft\User Account Pictures'
$backupZip = Join-Path $pictureDir 'LexBoosT_Backup.zip'

# Backup the original Microsoft account pictures once (before overwriting),
# so INSTALLSOFTS "Profile Picture > Restore" can bring them back.
if (-not (Test-Path $backupZip) -and (Test-Path (Join-Path $pictureDir 'user.png'))) {
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::CreateFromDirectory($pictureDir, $backupZip)
    } catch {
        # Non-fatal: the playbook keeps working, the Restore button will stay greyed.
    }
}

$img = [System.Drawing.Image]::FromFile((Get-Item (Join-Path (Split-Path -Parent $PSScriptRoot) 'user.png')))

$resolutions = @{
    "user.png"     = 448
    "user.bmp"     = 448
    "guest.png"    = 448
    "guest.bmp"    = 448
    "user-192.png" = 192
    "user-48.png"  = 48
    "user-40.png"  = 40
    "user-32.png"  = 32
}

# Set default profile pictures
foreach ($image in $resolutions.Keys) {
    $resolution = $resolutions[$image]

    $a = New-Object System.Drawing.Bitmap($resolution, $resolution)
    $graph = [System.Drawing.Graphics]::FromImage($a)
    $graph.DrawImage($img, 0, 0, $resolution, $resolution)
    $a.Save("$([Environment]::GetFolderPath('CommonApplicationData'))\Microsoft\User Account Pictures\$image")
}
# Exit cleanly
exit 0
