# Sets up Endless Steam Storage on Windows. Run it in PowerShell as administrator; it can be repeated.
# Creates an iSCSI drive on a Linux or Unraid server over SSH:
#   .\install.ps1 -Ssh root@192.0.2.10 -Folder /mnt/user/iscsi -Size 2000
# Uses an iSCSI drive that exists already, for example on a NAS:
#   .\install.ps1 -Server 192.0.2.10 [-Target iqn...] [-ChapUser NAME]
#Requires -RunAsAdministrator
[CmdletBinding(DefaultParameterSetName = 'Existing')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Ssh')][ValidatePattern('^root@[A-Za-z0-9.-]+$')][string]$Ssh,
    [Parameter(Mandatory, ParameterSetName = 'Ssh')][ValidatePattern('^/[A-Za-z0-9._/-]+$')][string]$Folder,
    [Parameter(Mandatory, ParameterSetName = 'Ssh')][ValidateRange(10, 999999)][int]$Size,      # gigabytes
    [Parameter(Mandatory, ParameterSetName = 'Existing')][ValidatePattern('^[A-Za-z0-9.-]+$')][string]$Server,
    [Parameter(ParameterSetName = 'Existing')][string]$Target,
    [Parameter(ParameterSetName = 'Existing')][string]$ChapUser,
    [ValidatePattern('^[D-Zd-z]$')][string]$Letter = 'S',
    [string]$User = "$env:USERDOMAIN\$env:USERNAME",             # the person who uses Steam
    [switch]$Format                                              # format an empty drive without asking
)
$ErrorActionPreference = 'Stop'
$PSDefaultParameterValues = @{ '*:ErrorAction' = 'Stop' }      # the disk and iSCSI commands ignore the line above
$Letter = $Letter.ToUpper()
$installFolder = "$env:ProgramFiles\Endless Steam Storage"
$sid = (New-Object Security.Principal.NTAccount $User).Translate([Security.Principal.SecurityIdentifier]).Value
if ($sid -eq 'S-1-5-18') { throw 'Name the person who uses Steam with -User' }
$steamFolder = (Get-ItemProperty 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam' -ErrorAction SilentlyContinue).InstallPath
if (-not $steamFolder -or -not (Test-Path "$steamFolder\steam.exe")) { throw 'Steam was not found. Install it first.' }
$steam = "$steamFolder\steam.exe"

# Connect the drive
Set-Service MSiSCSI -StartupType Automatic
Start-Service MSiSCSI
$initiator = (Get-InitiatorPort | Where-Object ConnectionType -match 'iSCSI').NodeAddress
if ($Ssh) {
    $Server = $Ssh -replace '^root@'
    $name = 'steam-' + ($env:COMPUTERNAME.ToLower() -replace '[^a-z0-9]', '-')
    $Target = "iqn.2026-12.io.github.endless-steam-storage:$name"
    # cmd passes the file on unchanged, a PowerShell pipe would change the line ends
    cmd /c "ssh $Ssh bash -s -- $Folder $name $Size $Target $initiator < `"$PSScriptRoot\..\server-create.sh`""
    if ($LASTEXITCODE -ne 0) { throw 'The drive was not created on the server.' }
}
if (-not (Get-IscsiTargetPortal -ErrorAction SilentlyContinue | Where-Object TargetPortalAddress -eq $Server)) {
    New-IscsiTargetPortal -TargetPortalAddress $Server | Out-Null
}
Update-IscsiTarget
$offers = @(Get-IscsiTargetPortal -TargetPortalAddress $Server | Get-IscsiTarget -ErrorAction SilentlyContinue)
"The name of this computer, if the server asks for it: $initiator"
if (-not $Target) {
    if ($offers.Count -eq 0) { throw "$Server offers no iSCSI drive to this computer. Allow the name above on the server." }
    if ($offers.Count -gt 1) { throw "$Server offers several drives. Choose one with -Target:`n$($offers.NodeAddress -join "`n")" }
    $Target = $offers[0].NodeAddress
}
$found = $offers | Where-Object NodeAddress -eq $Target
if (-not $found) { throw "$Server does not offer $Target to this computer." }
$login = @{ NodeAddress = $Target; TargetPortalAddress = $Server; IsPersistent = $false }
if ($ChapUser) {
    $secret = (New-Object Management.Automation.PSCredential 'x', (Read-Host "CHAP password for $ChapUser" -AsSecureString)).GetNetworkCredential().Password
    $login += @{ AuthenticationType = 'ONEWAYCHAP'; ChapUsername = $ChapUser; ChapSecret = $secret }
}
trap {      # leave nothing connected after a failure
    Disconnect-IscsiTarget -NodeAddress $Target -Confirm:$false -ErrorAction SilentlyContinue
    break
}
if (-not $found.IsConnected) { Connect-IscsiTarget @login | Out-Null }
$disk = $null
for ($i = 0; $i -lt 40 -and -not $disk; $i++) {
    Start-Sleep -Milliseconds 500
    $disk = Get-IscsiSession | Where-Object { $_.TargetNodeAddress -eq $Target -and $_.IsConnected } | Get-Disk -ErrorAction SilentlyContinue
}
if (-not $disk) { throw 'The drive did not appear.' }
if (@($disk).Count -ne 1) { throw 'The target has more than one drive.' }
if ($disk.IsOffline) { $disk | Set-Disk -IsOffline $false }
if ($disk.IsReadOnly) { $disk | Set-Disk -IsReadOnly $false }
$disk = Get-Disk -Number $disk.Number

# Format it only if it is completely empty
if ($disk.PartitionStyle -eq 'RAW') {
    # A drive that Linux formatted has no partition table and would look empty here: check the first 64 MB
    $stream = New-Object IO.FileStream("\\.\PhysicalDrive$($disk.Number)", 'Open', 'Read', 'ReadWrite')
    try {
        $bytes = New-Object byte[] 4MB
        foreach ($i in 1..16) {
            if ($stream.Read($bytes, 0, $bytes.Length) -ne $bytes.Length -or [BitConverter]::ToString($bytes).Trim('0', '-')) {
                throw 'The drive is not empty, but Windows cannot read it. Drives from the Linux version (XFS) do not work here. Nothing was changed.'
            }
        }
    } finally { $stream.Dispose() }
    if (-not $Format -and -not $Ssh) {
        "The drive is empty: $($disk.FriendlyName), $([math]::Round($disk.Size / 1GB)) GB"
        if ((Read-Host 'Format it with NTFS? Type yes') -ne 'yes') { throw 'Nothing was changed.' }
    }
    if (Test-Path "${Letter}:\") { throw "The letter ${Letter}: is in use. Choose another one with -Letter." }
    Initialize-Disk -Number $disk.Number -PartitionStyle GPT
    New-Partition -DiskNumber $disk.Number -UseMaximumSize -DriveLetter $Letter |
        Format-Volume -FileSystem NTFS -NewFileSystemLabel 'Steam Storage' -Confirm:$false | Out-Null
    "The new drive was formatted as ${Letter}:"
} else {
    $part = Get-Partition -DiskNumber $disk.Number | Where-Object Type -eq 'Basic'
    if (@($part).Count -ne 1) { throw 'The drive has an unexpected layout. Nothing was changed.' }
    if ($part.DriveLetter -ne $Letter) {
        if (Test-Path "${Letter}:\") { throw "The letter ${Letter}: is in use. Choose another one with -Letter." }
        $part | Set-Partition -NewDriveLetter $Letter
    }
    "The content of the existing drive ${Letter}: is kept."
}
New-Item -ItemType Directory -Force "${Letter}:\SteamLibrary" | Out-Null
icacls "${Letter}:\SteamLibrary" /grant "*${sid}:(OI)(CI)M" | Out-Null

# Install the scripts. Only administrators can change files in this folder.
New-Item -ItemType Directory -Force $installFolder | Out-Null
Copy-Item "$PSScriptRoot\drive.ps1", "$PSScriptRoot\launcher.ps1" $installFolder -Force
@{ Server = $Server; Target = $Target; Letter = $Letter; Serial = (Get-Disk -Number $disk.Number).SerialNumber; Steam = $steam } |
    ConvertTo-Json | Set-Content "$installFolder\config.json" -Encoding UTF8

# The CHAP password is stored for SYSTEM and administrators only
$secretFile = "$installFolder\chap.json"
if (Test-Path $secretFile) { Remove-Item $secretFile -Force }
if ($ChapUser) {
    New-Item -ItemType File $secretFile | Out-Null
    icacls $secretFile /inheritance:r /grant '*S-1-5-18:F' '*S-1-5-32-544:F' | Out-Null
    @{ User = $ChapUser; Secret = $secret } | ConvertTo-Json | Set-Content $secretFile -Encoding UTF8
}

# Connecting needs administrator rights. Two tasks do only that, and the user may start them.
$service = New-Object -ComObject Schedule.Service
$service.Connect()
foreach ($action in 'connect', 'disconnect') {
    $name = "Endless Steam Storage $action"
    $run = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" `
        -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$installFolder\drive.ps1`" $action"
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 3)
    Register-ScheduledTask $name -Action $run -Settings $settings -User 'SYSTEM' -RunLevel Highest -Force | Out-Null
    $service.GetFolder('\').GetTask($name).SetSecurityDescriptor("D:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;GRGX;;;$sid)", 0)
}

# Steam icons and autostart use the launcher. conhost --headless keeps the console window away.
$program = "$env:SystemRoot\System32\conhost.exe"
$arguments = "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$installFolder\launcher.ps1`""
$shell = New-Object -ComObject WScript.Shell
$userFolder = (Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$sid").ProfileImagePath
$places = "$env:PUBLIC\Desktop", "$userFolder\Desktop", "$env:ProgramData\Microsoft\Windows\Start Menu\Programs",
    "$userFolder\AppData\Roaming\Microsoft\Windows\Start Menu\Programs",
    "$userFolder\AppData\Roaming\Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar"
Get-ChildItem $places -Recurse -Filter *.lnk -ErrorAction SilentlyContinue | ForEach-Object {
    $link = $shell.CreateShortcut($_.FullName)
    if ($link.TargetPath -eq $steam) {
        $link.Arguments = ("$arguments $($link.Arguments)").Trim()
        $link.TargetPath = $program
        $link.IconLocation = "$steam,0"
        $link.Save()
        "Changed: $($_.FullName)"
    }
}
$runKey = "Registry::HKEY_USERS\$sid\Software\Microsoft\Windows\CurrentVersion\Run"
if ((Get-ItemProperty $runKey -ErrorAction SilentlyContinue).Steam) {
    Set-ItemProperty $runKey Steam "`"$program`" $arguments -silent"
    'Changed: Steam autostart'
}
"Done. Start Steam with its icon and add ${Letter}:\SteamLibrary once under Settings > Storage."
