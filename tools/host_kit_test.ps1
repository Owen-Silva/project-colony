# Test of tools/host/ on a real Windows (cloud only; tools/cloud_host_kit_win.sh starts it). The game file is the Godot
# exe copied into the project's folder as ProjectColony.exe: started there, it runs this project like the export does.
param([string]$Repo, [string]$World)
$ErrorActionPreference = 'Stop'
$Kit = Join-Path $Repo 'hostkit'
Copy-Item (Join-Path $Repo 'tools\host') $Kit -Recurse
$Ps = Join-Path $Kit 'colony-host.ps1'
$Exe = Join-Path $Repo 'ProjectColony.exe'
$HostLog = Join-Path $Kit 'logs\host.log'
$script:pass = 0; $script:fail = 0
function Check([string]$what, [bool]$ok, [string]$detail = '') {
    if ($ok) { $script:pass++; Write-Host "HOSTKIT ok    $what" } else { $script:fail++; Write-Host "HOSTKIT FAIL  $what  $detail" }
}
function Kit([string[]]$a) {
    $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $Ps @a 2>&1 | Out-String
    return @{ Out = $out; Code = $LASTEXITCODE }
}
function Lines([string]$pattern) { if (Test-Path $HostLog) { return @(Select-String -Path $HostLog -Pattern $pattern).Count } return 0 }
function Wait-Lines([string]$pattern, [int]$n, [int]$sec) {
    for ($i = 0; $i -lt $sec; $i++) { if ((Lines $pattern) -ge $n) { return $true }; Start-Sleep 1 }
    return $false
}
function Start-Kit { return Start-Process powershell.exe -PassThru -WindowStyle Hidden -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "{0}" -Unattended -Exe "{1}" -World "{2}" -Port 41796' -f $Ps, $Exe, $World) }
function Server { return Get-Process ProjectColony -ErrorAction SilentlyContinue }
$up = 'The server is up. Invite code: [A-Z0-9-]+'

$r = Kit @('-Status'); Check 'status before any setup says so' ($r.Out -match 'No server was ever set up') $r.Out
$r = Kit @('-Setup', '-Unattended', '-Exe', $Exe, '-World', $World, '-Port', '41796', '-Address', 'none'); $s = Kit @('-Status')
Check 'status after the set up, before the first start' ($r.Code -eq 0 -and $s.Code -eq 0 -and $s.Out -match 'NOT RUNNING' -and $s.Out -match 'Starts with Windows: no') $s.Out
$set = (Get-Item (Join-Path $Kit 'host.json')).LastWriteTime
$h = Start-Kit; [void]$h.Handle
Check 'starts and shows the invite code' (Wait-Lines $up 1 120) (Get-Content $HostLog -Raw -ErrorAction SilentlyContinue)
$r = Kit @('-Status'); Check 'status: running, code, not at boot' ($r.Out -match 'RUNNING since' -and $r.Out -match 'Invite code: \S+' -and $r.Out -match 'Starts with Windows: no') $r.Out
Check 'status: when it was last saved, no word about a disk with room' ($r.Out -match 'Last saved: \d{4}-' -and $r.Out -notmatch 'almost full') $r.Out
Check 'a start with nothing new leaves host.json alone (on a full disk it would end empty)' ((Get-Item (Join-Path $Kit 'host.json')).LastWriteTime -eq $set) ''
$r = Kit @('-Unattended'); Check 'a second start leaves the first alone' ($r.Code -eq 0 -and $r.Out -match 'already being kept running' -and @(Server).Count -eq 1) $r.Out
$r = Kit @('-Restore', '-Backup', 'latest', '-Unattended'); Check 'no restore while it runs' ($r.Code -eq 1 -and $r.Out -match 'Stop it first') $r.Out
$old = (Server).Id; Stop-Process -Id $old -Force; $t = Get-Date
Check 'a killed server comes back' ((Wait-Lines $up 2 120) -and (Server).Id -ne $old) ''
Check 'and the window says what happened, what it does and what is lost' ((Lines 'stopped unexpectedly \(code -?\d+\)\. Starting it again in \d+ seconds; up to about 3 minutes') -eq 1) ''
Write-Host ("HOSTKIT back after {0:n0} s" -f ((Get-Date) - $t).TotalSeconds)
$r = Kit @('-Stop'); Check 'stop saves and stops' ($r.Code -eq 0 -and $r.Out -match 'The world is saved' -and -not (Server)) $r.Out
Check 'and the window that kept it running ends (0)' ($h.WaitForExit(15000) -and $h.ExitCode -eq 0) "exit $($h.ExitCode)"
$r = Kit @('-Status'); Check 'status: not running, has backups' ($r.Out -match 'NOT RUNNING' -and $r.Out -match 'Backups: [1-9]') $r.Out
$r = Kit @('-Restore', '-Backup', '2020-01-01_00-00-00', '-Unattended'); Check 'a wrong backup name changes nothing' ($r.Code -eq 1 -and $r.Out -match 'Nothing was changed') $r.Out
$r = Kit @('-Restore', '-Backup', 'latest', '-Unattended'); Check 'restore the newest backup' ($r.Code -eq 0 -and $r.Out -match 'Restored \d{4}-') $r.Out

# Set up by hand with one world on the PC: it is listed and its number works (a list of one is no list in PowerShell).
$f = Join-Path $Repo 'kit_typed.txt'; Set-Content $f "1`r`n`r`n" -Encoding ASCII
$q = Start-Process powershell.exe -PassThru -WindowStyle Hidden -RedirectStandardInput $f -RedirectStandardOutput "$f.out" -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "{0}" -Setup' -f $Ps)
[void]$q.Handle; $done = $q.WaitForExit(60000); if (-not $done) { Stop-Process -Id $q.Id -Force }
$t = [string](Get-Content "$f.out" -Raw); Check 'set up by hand with one world' ($done -and $t -match '1\. .*last played' -and $t -match 'Saved') $t

# The port is taken: it says why, waits, and starts by itself once it can.
$hold = New-Object System.Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 41796); $hold.Start()
$h = Start-Kit; [void]$h.Handle
Check 'a taken port: says so and keeps trying' (Wait-Lines 'can not start: .*41796' 1 60) (Get-Content $HostLog -Raw)
$hold.Stop()
Check 'then starts by itself' (Wait-Lines $up 3 90) ''
$r = Kit @('-Stop'); Check 'stopped again' ($r.Code -eq 0 -and $h.WaitForExit(15000)) $r.Out

# Stop between two tries: the window that keeps trying ends too, and nothing comes up later.
$hold = New-Object System.Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 41796); $hold.Start()
$n = Lines 'Trying again in'; $u = Lines $up; $h = Start-Kit; [void]$h.Handle; [void](Wait-Lines 'Trying again in' ($n + 1) 60)
$r = Kit @('-Restore', '-Backup', 'latest', '-Unattended'); Check 'no restore while it keeps trying' ($r.Code -eq 1 -and $r.Out -match 'Stop it first') $r.Out
$r = Kit @('-Stop'); $ended = $h.WaitForExit(5000); $hold.Stop()
Check 'stop while it keeps trying: that ends too' ($r.Code -eq 0 -and $r.Out -match 'not start again by itself' -and $ended -and $h.ExitCode -eq 0) $r.Out
if (-not $ended) { Start-Sleep 35 }
Check 'and no server comes up later' (-not (Server) -and (Lines $up) -eq $u) (Get-Content $HostLog -Tail 4 | Out-String)
if (-not $ended) { [void](Kit @('-Stop')); [void]$h.WaitForExit(15000) }
$r = Kit @('-Stop'); Check 'stop with nothing running says so' ($r.Code -eq 0 -and $r.Out -match 'The server is not running\.') $r.Out

# Lane net-key: the server's own address and the old keys switch.
Check 'no address set: it says so' ((Lines 'no join address is set') -ge 1 -and (Lines 'Friends can still join') -ge 1) ''
$r = Kit @('-Setup', '-Unattended', '-Address', 'not an address'); Check 'a wrong address is refused' ($r.Code -eq 1 -and $r.Out -match 'That is not an address') $r.Out
$r = Kit @('-Setup', '-Unattended', '-Address', 'wss://Play.Example.org/, b.example.org', '-OldKeys', 'off'); Check 'address and old keys are saved' ($r.Code -eq 0 -and $r.Out -match 'Saved') $r.Out
$r = Kit @('-Status'); Check 'status shows the address' ($r.Out -match 'Address: play\.example\.org,b\.example\.org') $r.Out
$no = Lines 'no join address is set'

# Start with Windows: the task, run as at boot (S4U: nobody signed in, no window).
$r = Kit @('-AtBoot', '-Unattended'); $task = Get-ScheduledTask -TaskName 'Project Colony Server' -ErrorAction SilentlyContinue
Check 'the start with Windows is set' ($r.Code -eq 0 -and $task) $r.Out
if ($task) {
    Check 'at startup, no time limit, on battery too' ($task.Triggers[0].CimClass.CimClassName -eq 'MSFT_TaskBootTrigger' -and $task.Settings.ExecutionTimeLimit -eq 'PT0S' -and -not $task.Settings.StopIfGoingOnBatteries -and "$($task.Principal.LogonType)" -eq 'S4U') "$($task.Settings.ExecutionTimeLimit) $($task.Principal.LogonType)"
    Start-ScheduledTask -TaskName 'Project Colony Server'
    Check 'the task starts the server' (Wait-Lines $up 4 120) (Get-Content $HostLog -Tail 5 | Out-String)
    $mp = Get-Content (Join-Path $env:APPDATA "Godot\app_userdata\Project Colony\worlds\$World\mp.json") -Raw
    $cmd = (Get-CimInstance Win32_Process -Filter "Name='ProjectColony.exe'" | Select-Object -First 1).CommandLine
    Check 'the server got both' ($cmd -match '--address=play\.example\.org,b\.example\.org' -and $cmd -match '--old-keys=off' -and $mp -match '"old_off": *true' -and (Lines 'no join address is set') -eq $no) "$cmd"
    $r = Kit @('-Status'); Check 'status sees it' ($r.Out -match 'RUNNING since' -and $r.Out -match 'Starts with Windows: yes') $r.Out
    if (Server) { Stop-Process -Id (Server).Id -Force }
    Check 'the task brings a killed server back' (Wait-Lines $up 5 120) ''
    $r = Kit @('-Stop'); Check 'stop works on it' ($r.Code -eq 0 -and -not (Server)) $r.Out
    $r = Kit @('-NotAtBoot', '-Unattended'); Check 'the start with Windows is gone' ($r.Code -eq 0 -and -not (Get-ScheduledTask -TaskName 'Project Colony Server' -ErrorAction SilentlyContinue)) $r.Out
}

# Lane host-030: the save fails (here the world's file is held open, at home the disk is full): nobody is told it is saved.
$n = Lines $up; $h = Start-Kit; [void]$h.Handle; [void](Wait-Lines $up ($n + 1) 120)
$wf = Join-Path $env:APPDATA "Godot\app_userdata\Project Colony\worlds\$World\world.json"
Start-Sleep 5; $held = [IO.File]::Open($wf, 'Open', 'Read', 'Read')
$r = Kit @('-Stop'); $ended = $h.WaitForExit(15000); $held.Dispose()
Check 'a failed save: Stop says NOT saved' ($r.Code -eq 1 -and $r.Out -match 'NOT saved' -and $r.Out -notmatch 'world is saved') $r.Out
Check 'and so does the window that kept it running' ($ended -and (Get-Content $HostLog -Tail 1) -match 'NOT saved') (Get-Content $HostLog -Tail 3 | Out-String)
$n = Lines $up; $h = Start-Kit; [void]$h.Handle; [void](Wait-Lines $up ($n + 1) 120)
$r = Kit @('-Stop'); [void]$h.WaitForExit(15000); Check 'the next stop saves again' ($r.Code -eq 0 -and $r.Out -match 'The world is saved') $r.Out

# A disk with hardly any room: the same script, but it calls everything under 100 TB almost full.
$src = [IO.File]::ReadAllText($Ps); [IO.File]::WriteAllText($Ps, ($src -replace '\$LowDisk = 200 ', '$LowDisk = 100000000 '))
$n = Lines $up; $h = Start-Kit; [void]$h.Handle; [void](Wait-Lines $up ($n + 1) 120); Start-Sleep 12
$r = Kit @('-Status'); Check 'an almost full disk: Status and the window say so, once' ($r.Out -match 'almost full: \d+ MB left' -and (Lines 'almost full') -eq 1) $r.Out
[void](Kit @('-Stop')); [void]$h.WaitForExit(15000); [IO.File]::WriteAllText($Ps, $src)

# The game in a folder with brackets in its name, as in "Project Colony [v0.3.0]" (PowerShell reads those as a pattern),
# and the host folder in OneDrive. (mklink takes the / in D:/a/... for a switch, so it gets the path with \)
$ps1 = $Ps; $log1 = $HostLog; $exe1 = $Exe; $one = Join-Path $Repo 'Drive'; $odd = Join-Path $one "Tom's host & more"; [void][IO.Directory]::CreateDirectory($odd)
$game = Join-Path $env:TEMP 'Project Colony [v0.3.0]'; & cmd.exe /c mklink /J "$game" "$([IO.Path]::GetFullPath($Repo))" | Write-Host; $Exe = Join-Path $game 'ProjectColony.exe'
$Ps = Join-Path $odd 'colony-host.ps1'; [IO.File]::Copy($ps1, $Ps); $HostLog = Join-Path $odd 'logs\host.log'; $env:OneDrive = $one
$h = Start-Kit; [void]$h.Handle; $came = Wait-Lines $up 1 120; $t = [string](Get-Content -LiteralPath $HostLog -Raw -ErrorAction SilentlyContinue)
Check 'the game in a folder with brackets in its name works' $came $t
Check 'inside OneDrive it says to move it' ($t -match 'inside OneDrive') $t
$env:OneDrive = ''; $r = Kit @('-Status'); Check 'status there' ($r.Out -match 'RUNNING since' -and $r.Out -match 'Invite code: \S+') $r.Out
$r = Kit @('-Stop'); Check 'stop there' ($r.Code -eq 0 -and $r.Out -match 'The world is saved' -and $h.WaitForExit(15000)) $r.Out
$r = Kit @('-Restore', '-Backup', 'latest', '-Unattended'); Check 'restore there' ($r.Code -eq 0 -and $r.Out -match 'Restored \d{4}-') $r.Out
# The host folder itself in one: the server can not start from there, and it says what to do.
$odd = Join-Path $Repo 'Kit [new]'; [void][IO.Directory]::CreateDirectory($odd); $Ps = Join-Path $odd 'colony-host.ps1'; [IO.File]::Copy($ps1, $Ps); $Exe = $exe1
$r = Kit @('-Unattended', '-Exe', $Exe, '-World', $World, '-Port', '41796'); Check 'a host folder with brackets in its name: it says to rename it' ($r.Code -eq 1 -and $r.Out -match 'Rename that folder') $r.Out
$Ps = $ps1; $HostLog = $log1
Get-Content $HostLog | ForEach-Object { Write-Host "  | $_" }
if ($script:fail) { Write-Host "HOST KIT BAD pass=$($script:pass) fail=$($script:fail)"; exit 1 }
Write-Host "HOST KIT OK pass=$($script:pass) fail=0"
