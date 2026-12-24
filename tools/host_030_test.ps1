# The friends server rehearsal (cloud only; tools/cloud_host_030_win.sh starts it and says what the parts are). Every
# double-click is a real run of the .cmd file, every friend is a real game session (tools/qa/host_friend.gd).
# One line per step: "H030 ok|FAIL <what> (<seconds>)", then what is on the screen. "note" = only told, not judged.
param([string]$Part, [string]$NewExe, [string]$OldExe, [string]$SourceZip, [string]$New, [string]$Old, [string]$Godot, [string]$Out)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$Data = $env:APPDATA
$Kit = ''; $Exe = ''; $Id = ''
$Up = 'The server is up\. Invite code: \S+'
$Task = 'Project Colony Server'
$script:pass = 0; $script:fail = 0; $script:n = 0; $script:t0 = Get-Date

function Show([string]$text, [int]$last = 14) { $text.Trim() -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last $last | ForEach-Object { Write-Host "        | $_" } }
function Scene([string]$what) { Write-Host ''; Write-Host "== $what"; $script:t0 = Get-Date }
function Step([string]$what, $ok, [string]$screen = '') {
    $s = ((Get-Date) - $script:t0).TotalSeconds
    if ($ok) { $script:pass++; $w = 'ok  ' } else { $script:fail++; $w = 'FAIL' }
    Write-Host ('H030 {0}  {1} ({2:n0} s)' -f $w, $what, $s)
    if ($screen) { Show $screen }
    $script:t0 = Get-Date
}
# Something in a scene broke (not: a step that is not ok): told as a FAIL, and the next line goes on (the parts trap with it).
function Broke($e) { Step "the rehearsal broke: $($e.Exception.Message)" $false $e.ScriptStackTrace }
function Note([string]$what) { Write-Host "H030 note  $what" }
function Text([string]$f) { return [string](Get-Content $f -Raw -ErrorAction SilentlyContinue) + [string](Get-Content "$f.err" -Raw -ErrorAction SilentlyContinue) }
function Kill-It($id) { Stop-Process -Id $id -Force -ErrorAction SilentlyContinue }

# ---- the person at the host PC
function Open-Cmd([string]$file, [string[]]$typed = @()) {
    $script:n++
    $in = Join-Path $Out ('typed{0}.in' -f $script:n); $o = Join-Path $Out ('screen{0}.txt' -f $script:n)
    Set-Content -LiteralPath $in (($typed + @('', '')) -join "`r`n") -Encoding ASCII
    $p = Start-Process cmd.exe -ArgumentList ('/c ""{0}""' -f (Join-Path $Kit $file)) -PassThru -WindowStyle Hidden -RedirectStandardInput $in -RedirectStandardOutput $o -RedirectStandardError "$o.err"
    [void]$p.Handle
    return @{ P = $p; File = $o }
}
function Screen($w) { return Text $w.File }
function Click([string]$file, [string[]]$typed = @(), [int]$sec = 120) {
    $w = Open-Cmd $file $typed
    if (-not $w.P.WaitForExit($sec * 1000)) { & taskkill.exe /PID $w.P.Id /T /F | Out-Null; return (Screen $w) + "`n(still open after $sec s)" }
    return Screen $w
}
function Wait-Screen($w, [string]$pattern, [int]$sec) {
    for ($i = 0; $i -lt $sec * 2; $i++) { if ((Screen $w) -match $pattern) { return $true }; if ($w.P.HasExited) { return (Screen $w) -match $pattern }; Start-Sleep -Milliseconds 500 }
    return $false
}
function Drag { return '"{0}"' -f $Exe }
# (not "Dir": that is PowerShell's own word for a list of files, and it wins over a function)
function World-Dir { return Join-Path $env:APPDATA "Godot\app_userdata\Project Colony\worlds\$Id" }
function Code {     # (the server may be writing the file at this very moment)
    for ($i = 0; $i -lt 20; $i++) { try { $c = [string](Get-Content -LiteralPath (Join-Path (World-Dir) 'mp.json') -Raw | ConvertFrom-Json).code; if ($c) { return $c } } catch { }; Start-Sleep -Milliseconds 250 }
    throw 'no invite code in the world''s mp.json'
}
function Host-Log([string]$pattern) { $f = Join-Path $Kit 'logs\host.log'; if (Test-Path -LiteralPath $f) { return @(Select-String -LiteralPath $f -Pattern $pattern).Count } return 0 }
function Wait-Log([string]$pattern, [int]$n, [int]$sec) { for ($i = 0; $i -lt $sec * 2; $i++) { if ((Host-Log $pattern) -ge $n) { return $true }; Start-Sleep -Milliseconds 500 } return $false }
function Server-Log { $f = Get-ChildItem -LiteralPath (Join-Path $Kit 'logs') -Filter 'server-*.log' | Where-Object Name -notlike '*.err.log' | Sort-Object LastWriteTime | Select-Object -Last 1; if ($f) { return Text $f.FullName } return '' }
function Servers { return @(Get-CimInstance Win32_Process -Filter "Name LIKE 'ProjectColony%'" | Where-Object { $_.CommandLine -match '--server' }) }
function Kits { return @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -match 'colony-host\.ps1' }) }
# The plug is pulled: the script that watches the server first, so it can not start it again, then the server.
function Pull-Plug { foreach ($k in Kits) { Kill-It $k.ProcessId }; foreach ($s in Servers) { Kill-It $s.ProcessId }; Start-Sleep 1 }
function Save-Time { for ($i = 0; $i -lt 20; $i++) { $f = Get-Item -LiteralPath (Join-Path (World-Dir) 'world.json') -ErrorAction SilentlyContinue; if ($f) { return $f.LastWriteTime }; Start-Sleep -Milliseconds 100 }; return [datetime]::MinValue }
function Save-Age { return ((Get-Date) - (Save-Time)).TotalSeconds }
function Get-Kit([string]$to) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $z = [IO.Compression.ZipFile]::OpenRead($SourceZip)
    try {
        foreach ($e in $z.Entries) {
            if ($e.FullName -notmatch '^[^/]+/tools/host/([^/]+)$') { continue }
            [void][IO.Directory]::CreateDirectory($to)
            [IO.Compression.ZipFileExtensions]::ExtractToFile($e, (Join-Path $to $Matches[1]), $true)
        }
    } finally { $z.Dispose() }
}
# A program's words; what it says on stderr must not stop this script (Windows PowerShell 5.1 does that under Stop)
function Run([string]$what, [string[]]$with) { $ErrorActionPreference = 'Continue'; return (& $what $with 2>&1 | Out-String) }
function New-World([string]$name, [string]$src = $New) {
    $t = Run $Godot @('--headless', '--path', $src, '-s', 'tools/server_join_check.gd', '--', "--create=$name")
    if ($t -notmatch 'CHECK WORLD (\S+)') { Write-Host $t; Write-Host "HOST 030 $Part BAD no world"; exit 1 }
    return $Matches[1]
}

# ---- friends. $who 0 = the person at the host PC (the admin), 1.. = other people (profile 1 is the host's own key)
function Friend([int]$who, [string]$code = '', [string[]]$more = @(), [string]$src = $New) {
    $script:n++
    $o = Join-Path $Out ('friend{0}.txt' -f $script:n); $ctl = Join-Path $Out ('friend{0}.leave' -f $script:n)
    $a = @('--headless', '--path', $src, '-s', 'tools/qa/host_friend.gd', '--', "--name=Friend$who", "--ctl=$ctl") + $more
    if ($who) { $a += "--profile=$($who + 1)" }
    if ($code) { $a += "--code=$code" }
    $was = $env:APPDATA; $env:APPDATA = $Data      # (the full disk scene moves the server's data, never the friends')
    try { $p = Start-Process $Godot -ArgumentList $a -PassThru -WindowStyle Hidden -RedirectStandardOutput $o -RedirectStandardError "$o.err" } finally { $env:APPDATA = $was }
    [void]$p.Handle
    return @{ P = $p; File = $o; Ctl = $ctl }
}
function Lines-Of($f, [string]$pattern) { return @(([string](Get-Content $f.File -Raw -ErrorAction SilentlyContinue)) -split "`r?`n" | Where-Object { $_ -match $pattern }) }
function Wait-Friend($f, [string]$pattern, [int]$sec, [int]$count = 1) {
    for ($i = 0; $i -lt $sec * 2; $i++) { if ((Lines-Of $f $pattern).Count -ge $count) { return $true }; if ($f.P.HasExited) { break }; Start-Sleep -Milliseconds 500 }
    return (Lines-Of $f $pattern).Count -ge $count
}
function Leave($f) {
    Set-Content $f.Ctl 'leave' -Encoding ASCII
    if (-not $f.P.WaitForExit(30000)) { Kill-It $f.P.Id; return 'FRIEND did not leave in 30 s' }
    return [string]((Lines-Of $f '^FRIEND left') | Select-Object -Last 1)
}
function Last($f, [string]$pattern) { return [string]((Lines-Of $f $pattern) | Select-Object -Last 1) }
function First($f, [string]$pattern) { return [string]((Lines-Of $f $pattern) | Select-Object -First 1) }
function Num([string]$line, [string]$key) { if ($line -match "$key=(-?\d+)") { return [long]$Matches[1] } return -1 }
# "0:12:abcdef12" of one colony in a towns= list
function Town([string]$line, [long]$of) { if ($line -match 'towns=(\S+)') { foreach ($t in $Matches[1].Split(',')) { if ($t.StartsWith("${of}:")) { return $t } } } return "no colony $of" }
function Last-Tick($f) { if ((Last $f '^FRIEND tick \d') -match 'tick (\d+)') { return [long]$Matches[1] } return -1 }
# Two players' hashes at the ticks both have after tick $from; fewer than 5 of them prove nothing. A "FRIEND in" comes also when
# somebody else joins (everybody gets the world again): it takes back only what is newer than it, as after a restart.
function Kept-Cps($f) {
    $r = @()
    foreach ($l in Lines-Of $f '^FRIEND (in|cp) ') { if ($l -match '^FRIEND in') { $in = Num $l 'tick'; $r = @($r | Where-Object { (Num $_ 'tick') -le $in }) } else { $r += $l } }
    return $r
}
function Same-World($a, $b, [long]$from = -1) {
    $h = @{}; $both = 0; $bad = 0; $to = 0
    foreach ($l in Kept-Cps $a) { $h[(Num $l 'tick')] = (Num $l ' h') }
    foreach ($l in Kept-Cps $b) { $t = Num $l 'tick'; if ($t -gt $from -and $h.ContainsKey($t)) { $both++; $to = $t; if ($h[$t] -ne (Num $l ' h')) { $bad++ } } }
    $bad += (Lines-Of $a 'DESYNC|RESYNCED').Count + (Lines-Of $b 'DESYNC|RESYNCED').Count
    return @{ Ok = ($both -ge 5 -and $bad -eq 0); Text = "same hash at $both ticks (newest $to), different or desync $bad" }
}
function Drop-Friends { Get-CimInstance Win32_Process -Filter "Name LIKE 'Godot%'" | Where-Object { $_.CommandLine -match 'host_friend\.gd' } | ForEach-Object { Kill-It $_.ProcessId } }

function Finish {
    Drop-Friends; Pull-Plug
    if ($Kit -and (Test-Path -LiteralPath (Join-Path $Kit 'logs'))) { Get-ChildItem -LiteralPath (Join-Path $Kit 'logs') | ForEach-Object { Copy-Item -LiteralPath $_.FullName $Out -Force } }
    Get-ChildItem $Out | Where-Object { $_.Name -match '^typed|\.leave$' } | Remove-Item -ErrorAction SilentlyContinue
    if ($script:fail) { Write-Host "HOST 030 $Part BAD pass=$($script:pass) fail=$($script:fail)"; exit 1 }
    Write-Host "HOST 030 $Part OK pass=$($script:pass) fail=0"
    exit 0
}

try {
    if ($Part -eq 'A') { . (Join-Path $PSScriptRoot 'host_030_a.ps1') } else { . (Join-Path $PSScriptRoot 'host_030_b.ps1') }
} catch { Broke $_ }
Finish
