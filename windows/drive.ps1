# Connects and disconnects the network drive. Runs as SYSTEM through the two scheduled tasks that install.ps1 creates.
# Usage: drive.ps1 connect|disconnect
param([Parameter(Mandatory)][ValidateSet('connect', 'disconnect')][string]$Action)
$ErrorActionPreference = 'Stop'
$PSDefaultParameterValues = @{ '*:ErrorAction' = 'Stop' }      # the disk and iSCSI commands ignore the line above
$c = Get-Content "$PSScriptRoot\config.json" -Raw | ConvertFrom-Json      # written by install.ps1, only administrators can change it

function Get-Session { Get-IscsiSession -ErrorAction SilentlyContinue | Where-Object { $_.TargetNodeAddress -eq $c.Target -and $_.IsConnected } }

try {
    if ($Action -eq 'connect') {
        Start-Service MSiSCSI
        if (-not (Get-Session)) {
            if (-not (Get-IscsiTargetPortal -ErrorAction SilentlyContinue | Where-Object TargetPortalAddress -eq $c.Server)) {
                New-IscsiTargetPortal -TargetPortalAddress $c.Server | Out-Null
            }
            Update-IscsiTarget
            $login = @{ NodeAddress = $c.Target; TargetPortalAddress = $c.Server; IsPersistent = $false }
            if (Test-Path "$PSScriptRoot\chap.json") {
                $chap = Get-Content "$PSScriptRoot\chap.json" -Raw | ConvertFrom-Json
                $login += @{ AuthenticationType = 'ONEWAYCHAP'; ChapUsername = $chap.User; ChapSecret = $chap.Secret }
            }
            Connect-IscsiTarget @login | Out-Null
        }
        $disk = $null
        for ($i = 0; $i -lt 40 -and -not $disk; $i++) {
            $disk = Get-Session | Get-Disk -ErrorAction SilentlyContinue
            if (-not $disk) { Start-Sleep -Milliseconds 500 }
        }
        if (-not $disk -or $disk.SerialNumber -ne $c.Serial) { throw 'The drive was not found' }
        if ($disk.IsOffline) { $disk | Set-Disk -IsOffline $false }
        if ($disk.IsReadOnly) { $disk | Set-Disk -IsReadOnly $false }
        for ($i = 0; $i -lt 20 -and -not (Test-Path "$($c.Letter):\"); $i++) { Start-Sleep -Milliseconds 500 }
        if (-not (Test-Path "$($c.Letter):\")) { throw "The drive is connected, but has no letter $($c.Letter):" }
    } elseif (Get-Session) {
        if (Test-Path "$($c.Letter):\") { Write-VolumeCache -DriveLetter $c.Letter }
        # Windows refuses this while a program still has files open on the drive
        Disconnect-IscsiTarget -NodeAddress $c.Target -Confirm:$false
    }
    "$(Get-Date -Format s) $Action ok" | Set-Content "$PSScriptRoot\last-result.txt"
    exit 0
} catch {
    "$(Get-Date -Format s) $Action failed: $($_.Exception.Message)" | Set-Content "$PSScriptRoot\last-result.txt"
    exit 1
}
