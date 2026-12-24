# Part A of tools/host_030_test.ps1: HOST.md from top to bottom, two people playing, and the plug pulled.
trap { Broke $_; continue }
$Game = Join-Path $env:USERPROFILE 'Downloads\ProjectColony-windows'; $Exe = Join-Path $Game 'ProjectColony.exe'
$Kit = Join-Path $env:USERPROFILE 'Documents\host'

Scene 'You need: the game and the host folder'
[void](New-Item -ItemType Directory -Force $Game); Copy-Item $NewExe $Exe
Get-Kit $Kit
Step 'the host folder is in the Source code zip, under tools' (Test-Path (Join-Path $Kit 'Start Server.cmd')) ((Get-ChildItem $Kit | ForEach-Object Name) -join ', ')
$raw = [IO.File]::ReadAllText((Join-Path $Kit 'Start Server.cmd')); Step 'the .cmd files have Windows line ends' ($raw -match "`r`n" -and $raw -notmatch "[^`r]`n")
$s = Click 'Status.cmd'; Step 'Status before anything is set up' ($s -match 'No server was ever set up here') $s
$s = Click 'Stop Server.cmd'; Step 'Stop before anything is set up' ($s -match 'No server was ever set up here') $s
$s = Click 'Start Server.cmd' @((Drag)) 60; Step 'Start before a world is made says what to do' ($s -match 'Open the game, make a world') $s

Scene 'Set up'
$Id = New-World 'Friends'
$rules = @(Get-NetFirewallRule).Count
$w = Open-Cmd 'Start Server.cmd' @((Drag), '1', '')
$up1 = Wait-Screen $w $Up 180
Step 'Start Server: game, world, no address, then the invite code' $up1 (Screen $w)
if (-not $up1) { Show (Server-Log); return }
$s = Click 'Status.cmd'; Step 'Status: RUNNING, the code' ($s -match 'RUNNING since' -and $s -match 'Invite code: \S+') $s
$sid = @(Servers)[0].ProcessId
$tcp = @(Get-NetTCPConnection -OwningProcess $sid -State Listen -ErrorAction SilentlyContinue | ForEach-Object { "$($_.LocalAddress):$($_.LocalPort)" })
$udp = @(Get-NetUDPEndpoint -OwningProcess $sid -ErrorAction SilentlyContinue | ForEach-Object { "$($_.LocalAddress):$($_.LocalPort)" })
Step 'it listens on this PC only, so Windows has no firewall question to ask' ($tcp.Count -eq 1 -and $tcp[0] -eq '127.0.0.1:41730' -and $udp.Count -eq 0 -and @(Get-NetFirewallRule).Count -eq $rules) "tcp: $($tcp -join ' ')  udp: $($udp -join ' ')  firewall rules before/after: $rules/$(@(Get-NetFirewallRule).Count)"
$pr = Run powercfg.exe @('/requests'); Step 'Windows is asked to stay awake while it runs' ($pr -match 'SYSTEM:\s+\[PROCESS\][^\r\n]*powershell\.exe') $pr

Scene 'A friend joins, builds, leaves, comes back'
$x = Friend 1 'AAAA-AAAA' @('--once'); [void](Wait-Friend $x '^FRIEND ended' 90); Step 'a wrong code is refused in words' ((Last $x '^FRIEND ended') -match 'Wrong invite code') (Last $x '^FRIEND ended'); [void](Leave $x)
$own = Friend 0; $ok = Wait-Friend $own '^FRIEND in' 90; Step 'the person at the host PC joins without a code, as colony 0' ($ok -and (Num (Last $own '^FRIEND in') 'pid') -eq 0) (Last $own '^FRIEND in')
$ana = Friend 1 (Code); $ok = Wait-Friend $ana '^FRIEND in' 90; $anaPid = Num (Last $ana '^FRIEND in') 'pid'; Step 'a friend joins with the code' ($ok -and $anaPid -gt 0) (Last $ana '^FRIEND in')
Start-Sleep 150
$left = Leave $ana; $town = Town $left $anaPid
Step 'she plays 150 s and builds' ((Num $left 'placed') -gt 0 -and $town -match '^\d+:[1-9]') $left
Start-Sleep 15
$ana2 = Friend 1; $ok = Wait-Friend $ana2 '^FRIEND in' 90; $in = First $ana2 '^FRIEND in'
Step 'she comes back without the code: same colony, same town' ($ok -and (Num $in 'pid') -eq $anaPid -and (Town $in $anaPid) -eq $town) "left: $town`nback: $in"
Start-Sleep 45
$c = Same-World $own $ana; Step 'both saw the same world before she left' $c.Ok $c.Text
$c = Same-World $own $ana2; Step 'and after she came back' $c.Ok $c.Text

Scene 'Stop with people in it, and start again'
$s = Click 'Stop Server.cmd' @() 90; Step 'Stop Server' ($s -match 'The world is saved' -and @(Servers).Count -eq 0) $s
[void]$w.P.WaitForExit(20000); Step 'the Start Server window is done by itself' $w.P.HasExited (Screen $w)
[void](Wait-Friend $ana2 '^FRIEND ended' 20); Step 'the friend reads why' ((Lines-Of $ana2 '^FRIEND ended').Count -gt 0) (First $ana2 '^FRIEND ended')
$was = Last-Tick $ana2; $n0 = (Lines-Of $ana2 '^FRIEND in').Count
$w = Open-Cmd 'Start Server.cmd'; $ok = Wait-Screen $w $Up 120; Step 'Start Server again, no questions' $ok (Screen $w)
$ok = Wait-Friend $ana2 '^FRIEND in' 60 ($n0 + 1); $in = Last $ana2 '^FRIEND in'
Step 'the friend is back where she was' ($ok -and [Math]::Abs((Num $in 'tick') - $was) -le 60) "last tick on her screen $was, back at $(Num $in 'tick')"
$s = Click 'Start Server.cmd' @() 60; Step 'Start Server a second time does no harm' ($s -match 'already being kept running' -and @(Servers).Count -eq 1) $s

Scene 'Backups'
Leave $ana2 | Out-Null; Leave $own | Out-Null; Start-Sleep 3
$s = Click 'Status.cmd'; Step 'there is a backup' ($s -match 'Backups: [1-9]') $s
$code = Code; $bdir = Join-Path (World-Dir) 'backups'
# The first one was made before she joined. A day later (its name is changed) the next save makes one with her in it.
$i = 2; foreach ($b in @(Get-ChildItem $bdir -Directory)) { Rename-Item $b.FullName ((Get-Date).AddDays(-$i).ToString('yyyy-MM-dd') + '_23-50-00'); $i++ }
[void](Click 'Stop Server.cmd' @() 90); [void]$w.P.WaitForExit(20000)
$new1 = (Get-ChildItem $bdir -Directory | Sort-Object Name | Select-Object -Last 1); $yday = (Get-Date).AddDays(-1).ToString('yyyy-MM-dd') + '_23-50-00'
Rename-Item $new1.FullName $yday; Note "the newest backup is now called $yday, as if it were yesterday's"
$w = Open-Cmd 'Start Server.cmd'; [void](Wait-Screen $w $Up 120)
$ana = Friend 1; [void](Wait-Friend $ana '^FRIEND in' 90); Start-Sleep 60; $left = Leave $ana; $late = Num $left 'tick'; $lateTown = Town $left $anaPid; Start-Sleep 5
$names = @(Get-ChildItem $bdir -Directory | Sort-Object Name -Descending | ForEach-Object Name)
Step 'a new day gets its own backup at the first save' ($names[0].StartsWith((Get-Date).ToString('yyyy-MM-dd')) -and $names -contains $yday) ($names -join ', ')
$s = Click 'Restore Backup.cmd' @('1') 60; Step 'Restore while it runs: told to stop first' ($s -match 'Stop it first') $s
[void](Click 'Stop Server.cmd' @() 90); [void]$w.P.WaitForExit(20000)
$pick = [string]([array]::IndexOf($names, $yday) + 1)
$s = Click 'Restore Backup.cmd' @($pick) 90; Step "Restore Backup, number $pick" ($s -match "Restored $yday") $s
$w = Open-Cmd 'Start Server.cmd'; [void](Wait-Screen $w $Up 120)
$ana = Friend 1; [void](Wait-Friend $ana '^FRIEND in' 90); $in = First $ana '^FRIEND in'
Step 'the world is the older one, she still has her colony, the code is the same' ((Num $in 'pid') -eq $anaPid -and (Num $in 'tick') -lt $late -and (Code) -eq $code) "before the restore: tick $late $lateTown`nafter: $in"
[void](Leave $ana); [void](Click 'Stop Server.cmd' @() 90); [void]$w.P.WaitForExit(20000)
$kept = if ($s -match 'kept as backup (\d{4}-\d\d-\d\d_\d\d-\d\d-\d\d)') { $Matches[1] } else { '-' }
$names = @(Get-ChildItem $bdir -Directory | Sort-Object Name -Descending | ForEach-Object Name)
$s = Click 'Restore Backup.cmd' @([string]([array]::IndexOf($names, $kept) + 1)) 90
$w = Open-Cmd 'Start Server.cmd'; [void](Wait-Screen $w $Up 120); $ana = Friend 1; [void](Wait-Friend $ana '^FRIEND in' 90); $in = First $ana '^FRIEND in'
Step 'the restore is undone with the kept backup' ((Num $in 'tick') -ge $late -and (Town $in $anaPid) -eq $lateTown) "$s`n$in"
[void](Leave $ana); [void](Click 'Stop Server.cmd' @() 90); [void]$w.P.WaitForExit(20000)

Scene 'Start with Windows, and the plug is pulled while two people play'
$s = Click 'Start With Windows.cmd' @() 90; Step 'Start With Windows' ([bool](Get-ScheduledTask -TaskName $Task -ErrorAction SilentlyContinue)) $s
Note 'HOST.md says to double-click it "and say yes": that is the Windows permission question, which a runner does not show'
$u = Host-Log $Up; Start-ScheduledTask -TaskName $Task
Step 'the task starts the server with nobody at the PC' (Wait-Log $Up ($u + 1) 120) (Click 'Status.cmd')
$own = Friend 0; $ana = Friend 1; [void](Wait-Friend $own '^FRIEND in' 90); [void](Wait-Friend $ana '^FRIEND in' 90)
$first = Num (Last $own '^FRIEND in') 'tick'; $since = Get-Date
Start-Sleep 60
for ($i = 0; $i -lt 260 -and (Save-Age) -lt 168; $i++) { Start-Sleep 1 }      # just before the next autosave: the worst moment
$age = Save-Age; $tick = Last-Tick $ana; $rate = ((Last-Tick $own) - $first) / ((Get-Date) - $since).TotalSeconds
$n0 = (Lines-Of $ana '^FRIEND in').Count; $u = Host-Log $Up
Pull-Plug; Step 'the plug is pulled' (@(Servers).Count -eq 0 -and @(Kits).Count -eq 0) ("the last save was {0:n0} s old, the world at tick {1}, {2:n1} ticks a second" -f $age, $tick, $rate)
$s = Click 'Status.cmd'; Step 'Status says NOT RUNNING' ($s -match 'NOT RUNNING') $s
Stop-ScheduledTask -TaskName $Task -ErrorAction SilentlyContinue; Start-ScheduledTask -TaskName $Task       # what the restart does, 30 s after it
Step 'the server is back by itself' (Wait-Log $Up ($u + 1) 200) (Get-Content (Join-Path $Kit 'logs\host.log') -Tail 5 | Out-String)
$ok = Wait-Friend $ana '^FRIEND in' 90 ($n0 + 1); $in = Last $ana '^FRIEND in'; $lost = $tick - (Num $in 'tick')
Step 'the friend is back in the same colony, at most 3 minutes lost' ($ok -and (Num $in 'pid') -eq $anaPid -and $rate -gt 0 -and $lost / $rate -le 190) ("lost {0} ticks = {1:n0} s of play`n{2}" -f $lost, ($lost / [Math]::Max($rate, 0.1)), $in)
Start-Sleep 40; $from = [Math]::Max((Num (Last $own '^FRIEND in') 'tick'), (Num (Last $ana '^FRIEND in') 'tick'))
$c = Same-World $own $ana $from; Step 'both see the same world after it' $c.Ok $c.Text
[void](Leave $own); [void](Leave $ana)
$s = Click 'Stop Server.cmd' @() 90; Step 'Stop Server stops the one with no window too' ($s -match 'The world is saved' -and @(Servers).Count -eq 0) $s
$u = Host-Log $Up; Start-ScheduledTask -TaskName $Task; [void](Wait-Log $Up ($u + 1) 120); Pull-Plug
Stop-ScheduledTask -TaskName $Task -ErrorAction SilentlyContinue; Start-ScheduledTask -TaskName $Task; $script:t0 = Get-Date
Step 'the plug is pulled right after the start: it still comes back' (Wait-Log $Up ($u + 2) 240) (Get-Content (Join-Path $Kit 'logs\host.log') -Tail 5 | Out-String)
$o = Join-Path $Out 'plain_status.txt'
[void](Run runas.exe @('/trustlevel:0x20000', ('cmd.exe /c powershell.exe -NoProfile -ExecutionPolicy Bypass -File {0} -Status > {1} 2>&1' -f (Join-Path $Kit 'colony-host.ps1'), $o)))
Start-Sleep 12; $s = Text $o; Step 'Status without administrator rights' ($s -match 'RUNNING since \d{4}-') $s
$o = Join-Path $Out 'plain_stop.txt'
[void](Run runas.exe @('/trustlevel:0x20000', ('cmd.exe /c powershell.exe -NoProfile -ExecutionPolicy Bypass -File {0} -Stop > {1} 2>&1' -f (Join-Path $Kit 'colony-host.ps1'), $o)))
for ($i = 0; $i -lt 80 -and (Text $o) -notmatch 'Stopped|NOT saved|Problem|after a minute'; $i++) { Start-Sleep 1 }
$s = Text $o; Step 'Stop Server without administrator rights' ($s -match 'The world is saved' -and @(Servers).Count -eq 0) $s
[void](Click 'Stop Server.cmd' @() 90)
$s = Click 'Do Not Start With Windows.cmd' @() 90; Step 'Do Not Start With Windows' (-not (Get-ScheduledTask -TaskName $Task -ErrorAction SilentlyContinue)) $s

Scene 'The address friends join through'
Add-Content (Join-Path $env:SystemRoot 'System32\drivers\etc\hosts') "`r`n127.0.0.1 play.example.org`r`n127.0.0.1 other.example.org`r`n"
$s = Click 'Change Game Or World.cmd' @((Drag), '1', 'https://Play.Example.org/') 60; Step 'Change Game Or World takes the address' ($s -match 'Saved') $s
$w = Open-Cmd 'Start Server.cmd'; [void](Wait-Screen $w $Up 120)
# (like the tunnel: the names answer on the usual port, 80 here, and what comes in there goes on to the server)
Stop-Service W3SVC -Force -ErrorAction SilentlyContinue
Show (Run netsh.exe @('interface', 'portproxy', 'add', 'v4tov4', 'listenaddress=127.0.0.1', 'listenport=80', 'connectaddress=127.0.0.1', 'connectport=41730')) 3; Start-Sleep 2
$ana = Friend 1 '' @('--host=play.example.org', '--port=80'); Step 'a friend joins through that address' (Wait-Friend $ana '^FRIEND in' 60) (Last $ana '^FRIEND'); [void](Leave $ana)
$x = Friend 1 '' @('--host=play.example.org', '--once'); [void](Wait-Friend $x '^FRIEND ended' 60); Step 'with a port the host did not type she reads why not' ((Last $x '^FRIEND ended') -match 'does not know the address') (Last $x '^FRIEND ended'); [void](Leave $x)
$x = Friend 1 '' @('--host=other.example.org', '--port=80', '--once'); [void](Wait-Friend $x '^FRIEND ended' 60); Step 'through another address she reads why not' ((Last $x '^FRIEND ended') -match 'does not know the address') (Last $x '^FRIEND ended'); [void](Leave $x)
$own = Friend 0; Step 'the person at the host PC still joins straight' (Wait-Friend $own '^FRIEND in' 60) (Last $own '^FRIEND in'); [void](Leave $own)
[void](Click 'Stop Server.cmd' @() 90); [void]$w.P.WaitForExit(20000)

Scene 'The window is closed with its X'
$go = Join-Path $env:SystemDrive '\xclose.cmd'; Set-Content $go ('@call "{0}"' -f (Join-Path $Kit 'Start Server.cmd')) -Encoding ASCII
$u = Host-Log $Up; $p = Start-Process conhost.exe -ArgumentList "cmd.exe /c $go" -WorkingDirectory $Kit -PassThru; [void]$p.Handle
$ok = Wait-Log $Up ($u + 1) 120
$in = Get-CimInstance Win32_Process -Filter "ParentProcessId=$($p.Id) AND Name='cmd.exe'" | Select-Object -First 1
if ($in) {
    # WM_CLOSE to conhost's own window, from a program that shares the console for a moment
    $js = @"
`$t = Add-Type -PassThru -Namespace G -Name W -MemberDefinition '[DllImport("kernel32.dll")] public static extern bool FreeConsole(); [DllImport("kernel32.dll")] public static extern bool AttachConsole(int p); [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow(); [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);'
[void]`$t::FreeConsole(); [void]`$t::AttachConsole($($in.ProcessId)); [void]`$t::PostMessage(`$t::GetConsoleWindow(), 0x10, 0, 0)
"@
    [void](Start-Process powershell.exe -ArgumentList "-NoProfile -EncodedCommand $([Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($js)))" -PassThru -WindowStyle Hidden).WaitForExit(30000)
}
[void]$p.WaitForExit(20000); Start-Sleep 5
Step 'the X ends the window and the server, as HOST.md says' ($ok -and $p.HasExited -and @(Servers).Count -eq 0 -and @(Kits).Count -eq 0) (Server-Log)
$w = Open-Cmd 'Start Server.cmd'; Step 'Start Server goes on from the last save' (Wait-Screen $w $Up 120) (Screen $w)
$s = Click 'Stop Server.cmd' @() 90; Step 'the last Stop Server' ($s -match 'The world is saved') $s
