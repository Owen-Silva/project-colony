# HOST.md word by word, as somebody does it who only has the guide (cloud only; tools/cloud_host_guide_win.sh).
# Every step is one GUIDE line: ok, FAIL (the guide promises something that does not happen) or note (what is on screen).
param([string]$Repo, [string]$OldRepo, [string]$Godot, [string]$Out, [string]$Tag)
$ErrorActionPreference = 'Stop'
$Docs = Join-Path $env:USERPROFILE 'Documents'; $Kit = Join-Path $Docs 'host'
$GameDir = Join-Path $env:USERPROFILE 'Downloads\Project Colony'; $Exe = Join-Path $GameDir 'ProjectColony.exe'
$Worlds = Join-Path $env:APPDATA 'Godot\app_userdata\Project Colony\worlds'
$HostLog = Join-Path $Kit 'logs\host.log'
$script:pass = 0; $script:fail = 0; $script:n = 0
function Step([string]$what, [bool]$ok, [string]$screen = '') {
    if ($ok) { $script:pass++; Write-Host "GUIDE ok    $what" } else { $script:fail++; Write-Host "GUIDE FAIL  $what" }
    if ($screen) { $screen.Trim() -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 12 | ForEach-Object { Write-Host "        | $_" } }
}
function Note([string]$what) { Write-Host "GUIDE note  $what" }
# A double-click on one of the .cmd files, with what the person types. Returns the process and the file of its screen.
function Open-Cmd([string]$file, [string[]]$typed) {
    $script:n++
    $in = Join-Path $Out ("typed{0}.in" -f $script:n); $o = Join-Path $Out ("screen{0}.txt" -f $script:n)
    Set-Content $in (($typed + @('', '')) -join "`r`n") -Encoding ASCII
    $p = Start-Process cmd.exe -ArgumentList ('/c ""{0}""' -f (Join-Path $Kit $file)) -WorkingDirectory $Kit -PassThru -WindowStyle Hidden -RedirectStandardInput $in -RedirectStandardOutput $o -RedirectStandardError "$o.err"
    [void]$p.Handle
    return @{ P = $p; File = $o }
}
function Screen($w) { return [string](Get-Content $w.File -Raw -ErrorAction SilentlyContinue) + [string](Get-Content "$($w.File).err" -Raw -ErrorAction SilentlyContinue) }
function Click([string]$file, [string[]]$typed = @(), [int]$sec = 120) {
    $w = Open-Cmd $file $typed
    if (-not $w.P.WaitForExit($sec * 1000)) { & taskkill.exe /PID $w.P.Id /T /F | Out-Null; return (Screen $w) + "`n(still open after $sec s)" }
    return Screen $w
}
function Wait-Screen($w, [string]$pattern, [int]$sec) {
    for ($i = 0; $i -lt $sec; $i++) { if ((Screen $w) -match $pattern) { return $true }; if ($w.P.HasExited) { return (Screen $w) -match $pattern }; Start-Sleep 1 }
    return $false
}
function Servers { @(Get-CimInstance Win32_Process -Filter "Name LIKE 'ProjectColony%'" | Where-Object { $_.CommandLine -match '--server' }) }
function Code([string]$id) { return [string](Get-Content (Join-Path $Worlds "$id\mp.json") -Raw | ConvertFrom-Json).code }
# One player: joins, gets the world, leaves. $who = 0 is the person at the host PC.
function Friend([string]$src, [int]$who, [string]$code, [string[]]$more = @()) {
    $a = @('--headless', '--path', $src, '-s', 'tools/server_join_check.gd', '--', '--join', '--port=41730', '--timeout=90', "--name=Friend$who") + $more
    if ($who) { $a += "--profile=$($who + 1)" }   # (profile 1 is the host PC's own player)
    if ($code) { $a += "--code=$code" }
    $script:n++; $o = Join-Path $Out ("friend{0}.txt" -f $script:n)
    $p = Start-Process $Godot -ArgumentList $a -PassThru -WindowStyle Hidden -RedirectStandardOutput $o -RedirectStandardError "$o.err"
    [void]$p.Handle
    if (-not $p.WaitForExit(150000)) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; return 'CHECK BAD still running after 150 s' }
    $t = [string](Get-Content $o -Raw)
    return (($t -split "`r?`n" | Where-Object { $_ -match '^CHECK' }) -join "`n")
}
function PidOf([string]$t) { if ($t -match 'CHECK (?:IN|JOIN OK) pid=(\d+)') { return [int]$Matches[1] } return -1 }
function Same([string]$t, [int]$was) { return $was -ge 0 -and (PidOf $t) -eq $was }
# "Open the game, let it update, and close it": the game's own updater, pointed at the local releases page.
function Update-Game([string]$v, [string]$label) {
    $want = (Get-Content (Join-Path $Repo "..\srv\$v\ProjectColony.exe.sha256")).Split(' ')[0]
    $log = Join-Path $Out "update_$label.log"
    $p = Start-Process $Exe -ArgumentList @('--headless', "--update-url=http://127.0.0.1:8765/$v/latest.json", '--update-auto', '--log-file', ('"{0}"' -f $log)) -PassThru -WindowStyle Hidden
    [void]$p.Handle
    $done = $p.WaitForExit(240000)
    Start-Sleep 5
    $now = (Get-FileHash $Exe -Algorithm SHA256).Hash.ToLower()
    $seen = @(Select-String -Path $log -Pattern 'UPDATER' -ErrorAction SilentlyContinue | ForEach-Object { $_.Line }) -join "`n"
    Step "$label the game updates itself to 0.2.$v" ($done -and $now -eq $want) $seen
    # close the game it opened again (never the server)
    Get-CimInstance Win32_Process -Filter "Name LIKE 'ProjectColony%'" | Where-Object { $_.CommandLine -notmatch '--server' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Note "$label files next to the game: $((Get-ChildItem $GameDir | ForEach-Object Name) -join ', ')"
}
# The X of a console window, as the mouse does it: WM_CLOSE to it, from a program that shares the console for a moment.
# The window must be conhost's own (class ConsoleWindowClass): the stand-in window of a terminal app ignores WM_CLOSE.
function Close-Window([int]$id) {
    $code = @"
`$t = Add-Type -PassThru -Namespace G -Name W -MemberDefinition '[DllImport("kernel32.dll")] public static extern bool FreeConsole(); [DllImport("kernel32.dll")] public static extern bool AttachConsole(int p); [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow(); [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l); [DllImport("user32.dll")] public static extern int GetClassName(IntPtr h, System.Text.StringBuilder s, int n);'
[void]`$t::FreeConsole(); `$a = `$t::AttachConsole($id); `$h = `$t::GetConsoleWindow(); `$c = New-Object Text.StringBuilder 200; [void]`$t::GetClassName(`$h, `$c, 200)
[IO.File]::WriteAllText('$Out/close.txt', "attached=`$a window=`$(`$h -ne 0) class=`$c sent=`$(`$t::PostMessage(`$h, 0x10, 0, 0))")
"@
    $e = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($code))
    [void](Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -EncodedCommand $e" -PassThru -WindowStyle Hidden).WaitForExit(30000)
    return [string](Get-Content "$Out/close.txt" -Raw -ErrorAction SilentlyContinue)
}
function Stop-Any { foreach ($s in Servers) { Stop-Process -Id $s.ProcessId -Force -ErrorAction SilentlyContinue }; Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -match 'colony-host\.ps1' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue } }

Write-Host "== You need: the game ($Tag from the releases page) and the host folder"
[void](New-Item -ItemType Directory -Force $GameDir)
[Net.ServicePointManager]::SecurityProtocol = 'Tls12'; $ProgressPreference = 'SilentlyContinue'
Invoke-WebRequest "https://github.com/Owen-Silva/project-colony/releases/download/$Tag/ProjectColony-windows.zip" -OutFile "$GameDir\game.zip" -UseBasicParsing
Expand-Archive "$GameDir\game.zip" $GameDir -Force; Remove-Item "$GameDir\game.zip"
Step 'the zip has the game in it' (Test-Path $Exe) ((Get-ChildItem $GameDir | ForEach-Object Name) -join ', ')
Step 'the guide says where the host folder is' ((Test-Path (Join-Path $GameDir 'host')) -or (Get-Content (Join-Path $Repo 'tools\host\HOST.md') -Raw) -match 'Source code \(zip\)')
Copy-Item (Join-Path $Repo 'tools\host') $Kit -Recurse
Step 'Status before anything is set up' ($true) (Click 'Status.cmd')
Step 'Start Server before a world is made: says what to do' ((($s = Click 'Start Server.cmd' @(('"{0}"' -f $Exe)) 60)) -match 'Open the game, make a world') $s

Write-Host "== Set up, with $Tag"
$t = (& $Godot --headless --path $OldRepo -s tools/server_join_check.gd -- '--create=Friends' 2>&1 | Out-String)
if ($t -notmatch 'CHECK WORLD (\S+)') { Write-Host $t; Write-Host 'HOST GUIDE BAD no world'; exit 1 }
$Id = $Matches[1]
$w = Open-Cmd 'Start Server.cmd' @(('"{0}"' -f $Exe), '1', '')
$up = Wait-Screen $w 'The server is up\. Invite code: \S+' 180
Step "$Tag Start Server: asks, starts, shows the code" $up (Screen $w)
if (-not $up) { Get-ChildItem (Join-Path $Kit 'logs') | ForEach-Object { Note "$($_.Name): $((Get-Content $_.FullName -Tail 3) -join ' / ')" } }
if (-not $up) { Stop-Any; Write-Host 'HOST GUIDE BAD the server never came up, nothing more to try'; exit 1 }
Step "$Tag Status: RUNNING and the code" (($s = Click 'Status.cmd') -match 'RUNNING since' -and $s -match 'Invite code: \S+') $s
$r = Friend $OldRepo 1 (Code $Id); $ana = PidOf $r; Step "$Tag a friend joins with the code" ($ana -ge 0) $r
$r = Friend $OldRepo 2 (Code $Id); $ben = PidOf $r; Step "$Tag a second friend too" ($ben -ge 0 -and $ben -ne $ana) $r
$s = Click 'Stop Server.cmd' @() 150
Step "$Tag Stop Server can not stop it, and says what can" ($s -match 'v0\.2\.11 or older' -and @(Servers).Count -eq 1) $s
$r = Friend $OldRepo 0 '' @('--stop'); [void]$w.P.WaitForExit(30000)
Step "$Tag Stop server & Leave in the game (the person at the host PC)" (@(Servers).Count -eq 0 -and $w.P.HasExited) ($r + "`n" + (Screen $w))
Stop-Any

Write-Host "== Update $Tag to the next release"
Update-Game '11' 'A server stopped:'
$w = Open-Cmd 'Start Server.cmd' @()
Step 'the new version starts the old world' (Wait-Screen $w 'The server is up\. Invite code: \S+' 180) (Screen $w)
$r = Friend $Repo 1 '' @('--ver=0.2.11'); Step 'the first friend is back in their colony, no code' (Same $r $ana) $r
$r = Friend $Repo 2 '' @('--ver=0.2.11'); Step 'the second friend too' (Same $r $ben) $r
$r = Friend $OldRepo 3 (Code $Id); Step "a friend still on ${Tag} is told to update" ($r -match 'You need to update the game to 0\.2\.11') $r

Write-Host '== Every step of the guide with the new version'
Step 'Status: RUNNING and the code' (($s = Click 'Status.cmd') -match 'RUNNING since' -and $s -match 'Invite code: \S+') $s
Step 'Start Server a second time' (($s = Click 'Start Server.cmd' @() 60) -match 'already being kept running' -and @(Servers).Count -eq 1) $s
$s = Click 'Restore Backup.cmd' @('1') 60; Step 'Restore while it runs: told to stop first' ($s -match 'Stop it first') $s
$t0 = Get-Date; $s = Click 'Stop Server.cmd' @() 90; Step 'Stop Server saves and stops' ($s -match 'The world is saved' -and @(Servers).Count -eq 0) $s
Note ("Stop Server took {0:n0} s" -f ((Get-Date) - $t0).TotalSeconds)
[void]$w.P.WaitForExit(20000); Step 'the Start Server window ends by itself' $w.P.HasExited (Screen $w)
$s = Click 'Change Game Or World.cmd' @(('"{0}"' -f $Exe), '1', 'https://play.example.org/') 60; Step 'Change Game Or World takes the address' ($s -match 'Saved') $s
Step 'Status shows the address and backups' (($s = Click 'Status.cmd') -match 'play\.example\.org' -and $s -match 'Backups: [1-9]') $s
$s = Click 'Change Game Or World.cmd' @(('"{0}"' -f $Exe), '1', '') 60; Step 'Enter on the address question keeps the address' (($s = Click 'Status.cmd') -match 'Address: play\.example\.org') $s
$s = Click 'Change Game Or World.cmd' @(('"{0}"' -f $Exe), '1', 'none') 60; Step 'and none takes it away' (($s = Click 'Status.cmd') -match 'Address: none set') $s
$s = Click 'Restore Backup.cmd' @('1') 90; Step 'Restore Backup by its number' ($s -match 'Restored \d{4}-') $s
$w = Open-Cmd 'Start Server.cmd' @(); Step 'Start after the restore' (Wait-Screen $w 'The server is up' 120) (Screen $w)
$r = Friend $Repo 1 '' @('--ver=0.2.11'); Step 'the first friend is in their colony after the restore' (Same $r $ana) $r
[void](Click 'Stop Server.cmd' @() 90)

Write-Host '== The window is closed with its X instead'
# (conhost takes quotes apart in its own way, so it gets a path without spaces that does the double-click)
$go = [IO.Path]::GetFullPath((Join-Path $env:SystemDrive '\xclose.cmd')); Set-Content $go ('@call "{0}"' -f (Join-Path $Kit 'Start Server.cmd')) -Encoding ASCII
$p = Start-Process conhost.exe -ArgumentList "cmd.exe /c $go" -WorkingDirectory $Kit -PassThru
[void]$p.Handle
$c0 = @(Select-String $HostLog -Pattern 'The server is up').Count
for ($i = 0; $i -lt 90 -and @(Select-String $HostLog -Pattern 'The server is up').Count -le $c0; $i++) { Start-Sleep 1 }
$up = -not $p.HasExited -and @(Select-String $HostLog -Pattern 'The server is up').Count -gt $c0 -and @(Servers).Count -eq 1
$in = Get-CimInstance Win32_Process -Filter "ParentProcessId=$($p.Id) AND Name='cmd.exe'" | Select-Object -First 1
$x = if ($in) { Close-Window $in.ProcessId } else { 'no cmd.exe in the window' }; [void]$p.WaitForExit(20000); Start-Sleep 5
$kept = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -match 'colony-host\.ps1' }).Count
$left = @(Servers).Count; $slog = Get-ChildItem (Join-Path $Kit 'logs') -Filter 'server-*.log' | Where-Object Name -notlike '*.err.log' | Sort-Object LastWriteTime | Select-Object -Last 1
Step 'the X closes the window' ($up -and $in -and $p.HasExited -and $kept -eq 0) "server up before=$up window gone=$($p.HasExited) $x kit scripts left=$kept"
Step 'and that ends the server too, as the guide says' ($left -eq 0)
Note "servers left=$left; server log ends: $((Get-Content $slog.FullName -Tail 2) -join ' / ')"
$s = Click 'Status.cmd'; Note "Status then says: $(($s -split "`n")[0..2] -join ' / ')"
$w = Open-Cmd 'Start Server.cmd' @(); Step 'Start Server goes on from the last save' ((Wait-Screen $w 'The server is up' 120) -and @(Servers).Count -eq 1) (Screen $w)
$r = Friend $Repo 1 '' @('--ver=0.2.11'); Step 'the first friend is in their colony after the X' (Same $r $ana) $r
$s = Click 'Stop Server.cmd' @() 90; Step 'and Stop Server' ($s -match 'The world is saved' -and @(Servers).Count -eq 0) $s
Stop-Any

Write-Host '== Start With Windows, then an update with it on'
$s = Click 'Start With Windows.cmd' @('y') 90; Step 'Start With Windows' ([bool](Get-ScheduledTask -TaskName 'Project Colony Server' -ErrorAction SilentlyContinue)) $s
$c0 = @(Select-String $HostLog -Pattern 'The server is up').Count
Start-ScheduledTask -TaskName 'Project Colony Server'
for ($i = 0; $i -lt 120 -and @(Select-String $HostLog -Pattern 'The server is up').Count -le $c0; $i++) { Start-Sleep 1 }
Step 'after a restart the server is up with no window' (@(Servers).Count -eq 1) (Click 'Status.cmd')
Note 'somebody forgets to stop the server before the update'
Update-Game '12' 'B server running:'
Step 'B the server lives through the update' (@(Servers).Count -eq 1) (Click 'Status.cmd')
$s = Click 'Stop Server.cmd' @() 90; Step 'Stop Server stops that one too' ($s -match 'The world is saved' -and @(Servers).Count -eq 0) $s
$w = Open-Cmd 'Start Server.cmd' @(); Step 'Start Server after the update' (Wait-Screen $w 'The server is up' 120) (Screen $w)
Note "files next to the game: $((Get-ChildItem $GameDir | ForEach-Object Name) -join ', ')"
$r = Friend $Repo 2 '' @('--ver=0.2.12'); Step 'the second friend is in their colony' (Same $r $ben) $r
[void](Click 'Stop Server.cmd' @() 90)
$s = Click 'Do Not Start With Windows.cmd' @() 90; Step 'Do Not Start With Windows' (-not (Get-ScheduledTask -TaskName 'Project Colony Server' -ErrorAction SilentlyContinue)) $s
Stop-Any
Copy-Item (Join-Path $Kit 'logs\*') $Out -Force
Get-ChildItem $Out -Filter 'typed*' | Remove-Item
if ($script:fail) { Write-Host "HOST GUIDE BAD pass=$($script:pass) fail=$($script:fail)"; exit 1 }
Write-Host "HOST GUIDE OK pass=$($script:pass) fail=0"
