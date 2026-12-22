# Removes Endless Steam Storage from this computer. The drive and the games stay on the server.
#Requires -RunAsAdministrator
$ErrorActionPreference = 'Stop'
$PSDefaultParameterValues = @{ '*:ErrorAction' = 'Stop' }      # the disk and iSCSI commands ignore the line above
$folder = "$env:ProgramFiles\Endless Steam Storage"
$c = Get-Content "$folder\config.json" -Raw | ConvertFrom-Json
if (Get-Process steam -ErrorAction SilentlyContinue) { throw 'Close Steam first.' }

& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$folder\drive.ps1" disconnect
if ($LASTEXITCODE -ne 0) { throw "The drive could not be disconnected: $(Get-Content "$folder\last-result.txt")" }
Get-IscsiTargetPortal -ErrorAction SilentlyContinue | Where-Object TargetPortalAddress -eq $c.Server | ForEach-Object {
    # Other drives may come from the same server
    if (-not (Get-IscsiTarget -ErrorAction SilentlyContinue | Where-Object IsConnected)) { $_ | Remove-IscsiTargetPortal -Confirm:$false }
}
'connect', 'disconnect' | ForEach-Object { Unregister-ScheduledTask "Endless Steam Storage $_" -Confirm:$false -ErrorAction SilentlyContinue }

$shell = New-Object -ComObject WScript.Shell
$places = @("$env:PUBLIC\Desktop", "$env:ProgramData\Microsoft\Windows\Start Menu\Programs")
Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\S-1-5-21-*' | ForEach-Object {
    $places += "$($_.ProfileImagePath)\Desktop", "$($_.ProfileImagePath)\AppData\Roaming\Microsoft\Windows\Start Menu\Programs",
        "$($_.ProfileImagePath)\AppData\Roaming\Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar"
}
Get-ChildItem $places -Recurse -Filter *.lnk -ErrorAction SilentlyContinue | ForEach-Object {
    $link = $shell.CreateShortcut($_.FullName)
    if ($link.Arguments -like "*$folder\launcher.ps1*") {
        $link.Arguments = ($link.Arguments -replace '^.*launcher\.ps1"', '').Trim()
        $link.TargetPath = $c.Steam
        $link.Save()
    }
}
Get-ChildItem Registry::HKEY_USERS -ErrorAction SilentlyContinue | ForEach-Object {
    $key = "Registry::$($_.Name)\Software\Microsoft\Windows\CurrentVersion\Run"
    if ((Get-ItemProperty $key -ErrorAction SilentlyContinue).Steam -like "*$folder*") { Set-ItemProperty $key Steam "`"$($c.Steam)`" -silent" }
}
Remove-Item $folder -Recurse -Force
"Removed. The drive is still on the server $($c.Server): $($c.Target)"
