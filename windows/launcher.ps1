# Connects the network drive, starts Steam and disconnects the drive after Steam has ended.
# No param block on purpose: arguments such as -silent or a steam:// link belong to Steam.
$steamArgs = @($args | ForEach-Object { '"' + ($_ -replace '"', '') + '"' })
$c = Get-Content "$PSScriptRoot\config.json" -Raw | ConvertFrom-Json
Add-Type -AssemblyName System.Windows.Forms

function Show-Message($text, $buttons = 'OK') {
    # A hidden window as the owner keeps the message in front of other windows
    $owner = New-Object System.Windows.Forms.Form -Property @{ TopMost = $true }
    [System.Windows.Forms.MessageBox]::Show($owner, $text, 'Endless Steam Storage', $buttons, 'Information')
}
function Start-Steam {
    if ($steamArgs) { Start-Process $c.Steam -ArgumentList $steamArgs } else { Start-Process $c.Steam }
}
function Test-Steam { [bool](Get-Process steam -ErrorAction SilentlyContinue) }
function Test-Drive { Test-Path "$($c.Letter):\" }
function Invoke-Drive($action) {
    $name = "Endless Steam Storage $action"
    Start-ScheduledTask $name
    do { Start-Sleep -Milliseconds 500 } while ((Get-ScheduledTask $name).State -in 'Running', 'Queued')
    (Get-ScheduledTaskInfo $name).LastTaskResult -eq 0
}
function Get-Reason { Get-Content "$PSScriptRoot\last-result.txt" -ErrorAction SilentlyContinue }

# Started already: only pass on the call, for example a steam:// link
$mutex = New-Object System.Threading.Mutex($false, 'Local\EndlessSteamStorage')
try { $first = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $first = $true }
# Steam is gone, but the other launcher still disconnects the drive: wait for it, then connect again
while (-not $first) {
    if (Test-Steam) { Start-Steam; exit }
    try { $first = $mutex.WaitOne(500) } catch [System.Threading.AbandonedMutexException] { $first = $true }
}

if (-not (Test-Drive)) {
    $tcp = New-Object System.Net.Sockets.TcpClient
    try { $online = $tcp.ConnectAsync($c.Server, 3260).Wait(5000) } catch { $online = $false } finally { $tcp.Dispose() }
    if (-not $online) {
        Start-Steam
        Show-Message 'The server does not answer. Steam starts without the games on it.' | Out-Null
        exit
    }
    if (Test-Steam) {      # Steam looks for its libraries only when it starts
        if ((Show-Message 'Steam is already running and has to be restarted. Running games will be closed.' 'OKCancel') -ne 'OK') { exit }
        Start-Process $c.Steam -ArgumentList '-shutdown'
        for ($i = 0; $i -lt 60 -and (Test-Steam); $i++) { Start-Sleep 1 }
        if (Test-Steam) { Show-Message 'Steam could not be closed.' | Out-Null; exit 1 }
    }
    if (-not (Invoke-Drive connect)) {
        Start-Steam
        Show-Message "Steam starts without the games on the drive.`n`n$(Get-Reason)" | Out-Null
        exit 1
    }
}
Start-Steam

# Steam restarts itself for updates: disconnect only after it has been gone for ten seconds
for ($gone = 0; $gone -lt 5) {
    Start-Sleep 2
    if (Test-Steam) { $gone = 0 } else { $gone++ }
}
for ($i = 0; $i -lt 24; $i++) {
    if (Invoke-Drive disconnect) { exit 0 }
    Start-Sleep 5
}
Show-Message "The drive could not be disconnected. A program is probably still using it.`n`n$(Get-Reason)" | Out-Null
exit 1
