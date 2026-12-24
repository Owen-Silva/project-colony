# Part B of tools/host_030_test.ps1: a server that comes from v0.2.11, then everything somebody can get wrong.
trap { Broke $_; continue }
function Files([string]$d) { return ((Get-ChildItem -LiteralPath $d -File | ForEach-Object { "$($_.Name) $($_.Length)" }) -join ', ') }
function Bye($w) { $s = Click 'Stop Server.cmd' @() 90; if ($w) { [void]$w.P.WaitForExit(20000) }; return $s }

Scene 'A server on v0.2.11'
$Game = Join-Path $env:USERPROFILE 'Downloads\ProjectColony-windows'; $Exe = Join-Path $Game 'ProjectColony.exe'; $Kit = Join-Path $env:USERPROFILE 'Documents\host'
[void](New-Item -ItemType Directory -Force $Game); Copy-Item $OldExe $Exe; Get-Kit $Kit
$Id = New-World 'Friends' $Old
$w = Open-Cmd 'Start Server.cmd' @((Drag), '1', ''); $ok = Wait-Screen $w $Up 180; Step 'v0.2.11 runs in the host folder' $ok (Screen $w)
$own = Friend 0 '' @() $Old; [void](Wait-Friend $own '^FRIEND in' 90); $ana = Friend 1 (Code) @() $Old; $ok = Wait-Friend $ana '^FRIEND in' 90; $anaPid = Num (Last $ana '^FRIEND in') 'pid'
Step 'the owner and a friend play on it' ($ok -and $anaPid -gt 0) (Last $ana '^FRIEND in')
$x = Friend 2 (Code) @('--once'); [void](Wait-Friend $x '^FRIEND ended' 60); Step 'a friend who updated too early reads what is wrong' ((Last $x '^FRIEND ended') -match 'v?0\.2\.11') (Last $x '^FRIEND ended'); [void](Leave $x)
Start-Sleep 120; $left = Leave $ana; $town = Town $left $anaPid; $left0 = Leave $own; $town0 = Town $left0 0
$s = Click 'Stop Server.cmd' @() 100; Step 'Stop Server can not stop v0.2.11, and says what can' ($s -match 'v0\.2\.11 or older' -and @(Servers).Count -eq 1) $s
$r = Run $Godot @('--headless', '--path', $Old, '-s', 'tools/server_join_check.gd', '--', '--join', '--port=41730', '--stop', '--timeout=60'); [void]$w.P.WaitForExit(30000)
Step 'Stop server & Leave in the game does' (@(Servers).Count -eq 0 -and $w.P.HasExited) ((($r -split "`n") | Where-Object { $_ -match '^CHECK' }) -join "`n")

Scene 'Update the game to v0.3.0'
$log = Join-Path $Out 'update.log'
$p = Start-Process $Exe -ArgumentList @('--headless', '--update-url=http://127.0.0.1:8765/latest.json', '--update-auto', '--log-file', ('"{0}"' -f $log)) -PassThru -WindowStyle Hidden; [void]$p.Handle
$done = $p.WaitForExit(240000); Start-Sleep 5
Step 'v0.2.11 updates itself to v0.3.0' ($done -and (Get-FileHash $Exe).Hash -eq (Get-FileHash $NewExe).Hash) (Select-String -Path $log -Pattern 'UPDATER' -ErrorAction SilentlyContinue | ForEach-Object Line | Out-String)
Get-CimInstance Win32_Process -Filter "Name LIKE 'ProjectColony%'" | ForEach-Object { Kill-It $_.ProcessId }; Start-Sleep 2
Note "next to the game: $(Files $Game)"
$w = Open-Cmd 'Start Server.cmd'; $ok = Wait-Screen $w $Up 180; Step 'v0.3.0 starts the v0.2.11 world, no questions' $ok (Screen $w); Show (Server-Log)
$ana = Friend 1; $ok = Wait-Friend $ana '^FRIEND in' 90; $in = First $ana '^FRIEND in'
Step 'the friend has her v0.2.11 colony and town, no code' ($ok -and (Num $in 'pid') -eq $anaPid -and (Town $in $anaPid) -eq $town) "was: $town`nnow: $in"
Step 'the owner has his' ((Town $in 0) -eq $town0) "was: $town0`nnow: $(Town $in 0)"
$x = Friend 2 (Code) @('--once') $Old; [void](Wait-Friend $x '^FRIEND ended' 60); Step 'a friend still on v0.2.11 is told to update' ((Last $x '^FRIEND ended') -match 'You need to update the game to v?0\.3\.0') (Last $x '^FRIEND ended'); [void](Leave $x)
[void](Leave $ana); $s = Bye $w; Step 'Stop Server works now' ($s -match 'The world is saved') $s
$s = Click 'Status.cmd'; Step 'Status after the update' ($s -match 'NOT RUNNING' -and $s -match 'Backups: [1-9]') $s

Scene 'Two servers at once'
$w = Open-Cmd 'Start Server.cmd'; [void](Wait-Screen $w $Up 120)
$one = $Kit; $two = "$Kit - Copy"; Copy-Item -LiteralPath $one $two -Recurse
$Kit = $two; $s = Click 'Start Server.cmd' @() 40; Step 'a copied host folder, same world' ($s -match 'already being kept running' -and @(Servers).Count -eq 1) $s
$first = $Id; $Id = New-World 'Second'
Remove-Item -LiteralPath (Join-Path $two 'host.json')
$w2 = Open-Cmd 'Start Server.cmd' @((Drag), '1', ''); [void](Wait-Screen $w2 'Trying again' 90); $s = Screen $w2
Step 'a second world on the same PC: told why it can not run' ($s -match 'can not start' -and $s -match '41730' -and @(Servers).Count -eq 1) $s
& taskkill.exe /PID $w2.P.Id /T /F | Out-Null
$Kit = $one; $Id = $first; $s = Bye $w; Step 'the first server never noticed' ($s -match 'The world is saved') $s

Scene 'The port is taken by another program'
# (held by a program of its own: every program this script starts would inherit its open port, and hold it on)
$l = Start-Process powershell.exe -PassThru -WindowStyle Hidden -ArgumentList '-NoProfile -Command "$l = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 41730); $l.Start(); Start-Sleep 900"'
for ($i = 0; $i -lt 60 -and -not (Get-NetTCPConnection -LocalPort 41730 -State Listen -ErrorAction SilentlyContinue); $i++) { Start-Sleep -Milliseconds 500 }
$w = Open-Cmd 'Start Server.cmd'; [void](Wait-Screen $w 'Trying again' 90); $s = Screen $w; Kill-It $l.Id
Step 'it says so' ($s -match 'can not start' -and $s -match '41730') $s
Step 'and comes up by itself when the port is free' (Wait-Screen $w $Up 90) (Screen $w); [void](Bye $w)
$l = Start-Process powershell.exe -PassThru -WindowStyle Hidden -ArgumentList '-NoProfile -Command "$l = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 41730); $l.Start(); Start-Sleep 900"'
for ($i = 0; $i -lt 60 -and -not (Get-NetTCPConnection -LocalPort 41730 -State Listen -ErrorAction SilentlyContinue); $i++) { Start-Sleep -Milliseconds 500 }
$w = Open-Cmd 'Start Server.cmd'; [void](Wait-Screen $w 'Trying again' 90); $s = Bye $null; Start-Sleep 2; Kill-It $l.Id
Step 'Stop Server while it keeps trying ends that window too' (@(Kits).Count -eq 0) "$s`n$(Screen $w)"
if (@(Kits).Count) { & taskkill.exe /PID $w.P.Id /T /F | Out-Null; Pull-Plug }

Scene 'Odd folders'
$i = 0
foreach ($d in @("OneDrive\Documents\Owen's games & more (new)", 'Desktop\Project Colony [v0.3.0]')) {
    $i++; $base = Join-Path $env:USERPROFILE $d; $Kit = if ($i -eq 1) { Join-Path $base 'host' } else { Join-Path $env:USERPROFILE 'Desktop\host' }; $Exe = Join-Path $base 'ProjectColony.exe'
    [void][IO.Directory]::CreateDirectory($base); Copy-Item $NewExe (Join-Path $env:TEMP 'pc.exe'); [IO.File]::Copy((Join-Path $env:TEMP 'pc.exe'), $Exe, $true); Get-Kit $Kit
    $env:OneDrive = Join-Path $env:USERPROFILE 'OneDrive'
    $typed = if ($i -eq 1) { @('1', '') } else { @((Drag), '1', '') }      # (the game is not next to that host folder, so it asks for it first)
    $c = Click 'Change Game Or World.cmd' $typed 60; $s = Click 'Status.cmd'; Step 'Status after the set up, before the first start' ($s -match 'NOT RUNNING' -and $s -match 'Starts with Windows' -and $s -notmatch 'Problem') "$c`n$s"
    Remove-Item -LiteralPath (Join-Path $Kit 'host.json')
    $w = Open-Cmd 'Start Server.cmd' $typed
    $ok = Wait-Screen $w $Up 90; $s = Screen $w; Step "Start Server in $d" $ok $s
    if ($i -eq 1) { Step 'it says that OneDrive is no good place' ($s -match 'inside OneDrive') }
    if (-not $ok) { & taskkill.exe /PID $w.P.Id /T /F | Out-Null; Pull-Plug; continue }
    $s = Click 'Status.cmd'; Step 'Status there' ($s -match 'RUNNING since') $s
    $s = Bye $w; Step 'Stop there' ($s -match 'The world is saved') $s
    [void](Click 'Start With Windows.cmd' @() 90); $u = Host-Log $Up; Start-ScheduledTask -TaskName $Task -ErrorAction SilentlyContinue
    Step 'Start With Windows there' (Wait-Log $Up ($u + 1) 90) (Get-Content -LiteralPath (Join-Path $Kit 'logs\host.log') -Tail 4 | Out-String)
    [void](Bye $null); [void](Click 'Do Not Start With Windows.cmd' @() 60)
}
$env:OneDrive = ''
$Kit = Join-Path $env:USERPROFILE 'Desktop\Project Colony [v0.3.0]\host'; Get-Kit $Kit
$s = Click 'Start Server.cmd' @((Drag), '1', '') 60; Step 'the host folder in a folder with brackets: it says to rename it' ($s -match 'Rename that folder') $s

Scene 'The disk is full'
$dp = Join-Path $Out 'dp.in'; Set-Content $dp "create vdisk file=$env:SystemDrive\hostdisk.vhdx maximum=400 type=expandable`r`nattach vdisk`r`ncreate partition primary`r`nformat fs=ntfs quick label=small`r`nassign letter=R" -Encoding ASCII
Show (& diskpart.exe /s $dp | Out-String) 4; Remove-Item $dp
$Exe = Join-Path $Game 'ProjectColony.exe'; $Kit = 'R:\host'; Get-Kit $Kit
[void](New-Item -ItemType Directory -Force 'R:\Data'); $env:APPDATA = 'R:\Data'
$Id = New-World 'Small disk'
$w = Open-Cmd 'Start Server.cmd' @((Drag), '1', ''); Step 'the server and its world on a small disk' (Wait-Screen $w $Up 120) (Screen $w)
$ana = Friend 1 (Code); [void](Wait-Friend $ana '^FRIEND in' 90); $anaPid = Num (Last $ana '^FRIEND in') 'pid'; Start-Sleep 60; $left = Leave $ana; $town = Town $left $anaPid; Start-Sleep 5
$good = Save-Time; Note "last good save $good, tick $(Num $left 'tick'), $(Files (World-Dir))"
$k = 0; foreach ($keep in 1048576, 65536, 4096, 0, 0, 0) { $free = (New-Object IO.DriveInfo 'R').AvailableFreeSpace; if ($free -gt $keep) { $k++; & fsutil.exe file createnew "R:\fill$k.bin" ($free - $keep) | Out-Null } }
Step 'the disk is full now' ((New-Object IO.DriveInfo 'R').AvailableFreeSpace -lt 100000) "free: $((New-Object IO.DriveInfo 'R').AvailableFreeSpace) bytes"
$ana = Friend 1; [void](Wait-Friend $ana '^FRIEND in' 90); Start-Sleep 60; $left2 = Leave $ana; Start-Sleep 12
Step 'the Start Server window tells the host' ((Screen $w) -match 'almost full') (Screen $w); Note 'the server log ends:'; Show (Server-Log) 5
$s = Click 'Status.cmd'; Step 'Status tells it too' ($s -match 'almost full') $s
$s = Bye $w; $now = Save-Time
Step 'Stop Server does not say the world is saved when it is not' ($s -notmatch 'The world is saved' -or $now -gt $good) $s
Show (Screen $w) 4; Note "world.json is from $now; $(Files (World-Dir))"
$w = Open-Cmd 'Start Server.cmd'; [void](Wait-Screen $w "$Up|Trying again|Problem" 60); Note 'Start Server on the full disk:'; Show (Screen $w); [void](Bye $w); if (-not $w.P.HasExited) { & taskkill.exe /PID $w.P.Id /T /F | Out-Null }; Pull-Plug
Get-ChildItem 'R:\fill*.bin' | Remove-Item
$h = Text (Join-Path $Kit 'host.json'); Step 'the settings survived the full disk' ($h -match '"world"') "host.json has $($h.Length) letters"
$w = Open-Cmd 'Start Server.cmd' @((Drag), '1', ''); $ok = Wait-Screen $w $Up 90; Step 'with room again the server starts, no questions' ($ok -and (Screen $w) -notmatch 'Which world') ((Screen $w) + (Server-Log))
$ana = Friend 1; $ok = Wait-Friend $ana '^FRIEND in' 60; $in = First $ana '^FRIEND in'
Step 'and the friend has her colony, from the last good save, no code' ($ok -and (Num $in 'pid') -eq $anaPid -and (Num $in 'tick') -ge (Num $left 'tick') - 60) "good: $left`nlost: $left2`nnow:  $in"
[void](Leave $ana); $s = Bye $w; Step 'and it saves again' ($s -match 'The world is saved') $s
