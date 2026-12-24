# Project Colony: keeps a friends server running on this PC. Read HOST.md first. Double-click the .cmd files next to
# this one; they call this script with one of:
#   (nothing)        start the server and keep it running (starts it again after a crash)
#   -Stop            save and stop it
#   -Status          is it running, the invite code, the newest backups
#   -Restore         pick a backup and put it back (the server must be stopped)
#   -AtBoot / -NotAtBoot   start with Windows, before anyone signs in / undo that (asks for administrator)
#   -Setup           choose the game file, the world and the address friends join through again
#   -Address A[,B]   that address without a question, e.g. play.example.org ("none" = no address)
#   -OldKeys off|on  off: a colony still on a player key from before signed joins needs a claim code
# Settings are in host.json and logs in logs\, both next to this script. Windows PowerShell 5.1, plain ASCII.
param(
    [switch]$Stop, [switch]$Status, [switch]$Restore, [switch]$AtBoot, [switch]$NotAtBoot, [switch]$Setup,
    [switch]$Unattended,          # no questions (the task at boot, tests)
    [string]$Backup = '',         # -Restore: which one (a name or "latest") instead of asking
    [string]$Exe = '', [string]$World = '', [int]$Port = 0,
    [string]$Address = '', [ValidateSet('', 'on', 'off')][string]$OldKeys = '',
    [string]$User = ''            # -AtBoot: who the server runs as (kept across the administrator prompt)
)
$ErrorActionPreference = 'Stop'
$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
$ConfigFile = Join-Path $Here 'host.json'
$LogDir = Join-Path $Here 'logs'
$Worlds = Join-Path $env:APPDATA 'Godot\app_userdata\Project Colony\worlds'
$TaskName = 'Project Colony Server'
$KeepLogs = 20
$MaxLog = 64MB       # disk space one log may take while the server runs (Limit-Log)
$LowDisk = 200       # MB left on the world's disk: under that the host is warned

function Say([string]$text) {
    $line = '{0}  {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $text
    Write-Host $line
    try { Add-Content -LiteralPath (Join-Path $LogDir 'host.log') -Value $line -Encoding ASCII } catch { }
}

function Read-Config {
    if (Test-Path -LiteralPath $ConfigFile) { return Get-Content -LiteralPath $ConfigFile -Raw | ConvertFrom-Json }
    return $null
}

# Only when something changed, and whole or not at all: on a full disk a plain write leaves an empty file.
function Save-Config($c) {
    $new = $c | ConvertTo-Json
    $was = Read-Config
    if ($was -and ($was | ConvertTo-Json) -eq $new) { return }
    [IO.File]::WriteAllText("$ConfigFile.new", $new, (New-Object Text.UTF8Encoding $true))
    if (Test-Path -LiteralPath $ConfigFile) { [IO.File]::Replace("$ConfigFile.new", $ConfigFile, [NullString]::Value) } else { [IO.File]::Move("$ConfigFile.new", $ConfigFile) }
}

function Find-Worlds {
    if (-not (Test-Path -LiteralPath $Worlds)) { return @() }
    $list = foreach ($d in Get-ChildItem -LiteralPath $Worlds -Directory) {
        $f = Join-Path $d.FullName 'meta.json'
        if (Test-Path -LiteralPath $f) {
            $name = $d.Name
            try { $name = (Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json).name } catch { }
            [pscustomobject]@{ Id = $d.Name; Name = $name; When = (Get-Item -LiteralPath $f).LastWriteTime }
        }
    }
    return @($list | Sort-Object When -Descending)
}

# (Start-Process reads a [ in the folder it starts in as a pattern, as in "Project Colony [v0.3.0]")
function Game-Folder($c) { return [Management.Automation.WildcardPattern]::Escape((Split-Path -Parent $c.exe)) }

function Pick([string]$title, $items, [scriptblock]$show) {
    $items = @($items)      # (a list of one arrives as the thing itself, and that has no Count)
    Write-Host ''
    Write-Host $title
    for ($i = 0; $i -lt $items.Count; $i++) { Write-Host ('  {0}. {1}' -f ($i + 1), (& $show $items[$i])) }
    while ($true) {
        $a = Read-Host 'Type its number and press Enter'
        $n = 0
        if ([int]::TryParse($a, [ref]$n) -and $n -ge 1 -and $n -le $items.Count) { return $items[$n - 1] }
    }
}

# "wss://Play.Example.org/, b.example.org" -> "play.example.org,b.example.org". $null = one of them is no address.
function Clean-Address([string]$text) {
    $all = @()
    foreach ($a in $text.Split(',')) {
        $a = ($a.Trim().ToLower() -replace '^(wss?|https?)://', '') -replace '[/?].*$', ''
        if ($a -eq '') { continue }
        if ($a -notmatch '^(\[[0-9a-f:.]+\]|[a-z0-9_-]+(\.[a-z0-9_-]+)*)(:[0-9]{1,5})?$') { return $null }
        $all += $a
    }
    return ($all -join ',')
}

# The address friends join through: a proof a player made for another server is refused only when the server knows its own.
function Set-Address($c, [bool]$again) {
    $new = $null -eq $c.PSObject.Properties['address']      # (a host.json from before there was one)
    if ($new) { $c | Add-Member address '' }
    if ($null -eq $c.PSObject.Properties['oldKeys']) { $c | Add-Member oldKeys '' }
    if ($OldKeys) { $c.oldKeys = $OldKeys }
    if ($Address) {
        $a = if ($Address -eq 'none') { '' } else { Clean-Address $Address }
        if ($null -eq $a) { throw "That is not an address: $Address. Give a name like play.example.org." }
        $c.address = $a
    } elseif (($again -or $new) -and -not $Unattended -and -not $Restore) {
        # (Enter keeps what is set: this also runs when somebody only picks another world, and must not lose it unseen)
        $keep = if ($c.address) { "Enter = keep $($c.address), none = no address" } else { 'Enter = none' }
        do {
            $a = (Read-Host "The address friends join through, like play.example.org (the public hostname of your tunnel; $keep)").Trim()
            $a = if ($a -eq '') { [string]$c.address } elseif ($a -eq 'none') { '' } else { Clean-Address $a }
            if ($null -eq $a) { Write-Host 'That is not an address.' }
        } while ($null -eq $a)
        $c.address = $a
    }
}

function Get-Setup([bool]$again) {
    # (Windows PowerShell can not write a program's log to such a path, however it is spelled)
    if ($Here -match '[\[\]]') { throw "This host folder has a [ or ] in its path, and Windows can not run the server from there: $Here. Rename that folder or move this one, for example to C:\ColonyServer." }
    $c = Read-Config
    if ($null -eq $c) { $c = [pscustomobject]@{ exe = ''; world = ''; port = 41730 } }
    if ($Exe) { $c.exe = $Exe }
    if ($World) { $c.world = $World }
    if ($Port) { $c.port = $Port }
    if ($again -or -not $c.exe -or -not (Test-Path -LiteralPath $c.exe)) {
        $near = @((Join-Path $Here 'ProjectColony.exe'), (Join-Path (Split-Path -Parent $Here) 'ProjectColony.exe')) | Where-Object { Test-Path -LiteralPath $_ }
        if ($near) { $c.exe = @($near)[0] }
        elseif ($Unattended) { throw "The game file is not there: $($c.exe). Run Start Server.cmd once by hand." }
        else {
            do { $c.exe = (Read-Host 'Drag ProjectColony.exe onto this window and press Enter').Trim(' "''&') } until ($c.exe -and (Test-Path -LiteralPath $c.exe))
        }
    }
    if ($again -or -not $c.world -or -not (Test-Path -LiteralPath (Join-Path $Worlds $c.world))) {
        if ($Unattended) { throw "The world '$($c.world)' is not on this PC. Run Start Server.cmd once by hand." }
        $all = @(Find-Worlds)
        if ($all.Count -eq 0) { throw 'There is no world on this PC yet. Open the game, make a world, save, close the game, then try again.' }
        $c.world = (Pick 'Which world is the friends server?' $all { param($w) '{0}   (last played {1:yyyy-MM-dd HH:mm})' -f $w.Name, $w.When }).Id
    }
    Set-Address $c $again
    foreach ($o in $env:OneDrive, $env:OneDriveConsumer, $env:OneDriveCommercial) {
        if ($o -and ("$Here\").StartsWith("$($o.TrimEnd('\'))\", 'OrdinalIgnoreCase')) {
            Say 'This host folder is inside OneDrive, which copies its logs, with the invite code, to the internet. Better: stop the server and move the folder, for example to C:\ColonyServer.'
            break
        }
    }
    Save-Config $c
    return $c
}

# The running server of this world, from the lock the game keeps in the world's folder. $null = not running.
function Get-Server($c) {
    $f = Join-Path (Join-Path $Worlds $c.world) 'colony.lock'
    if (-not (Test-Path -LiteralPath $f)) { return $null }
    try { $l = Get-Content -LiteralPath $f -Raw | ConvertFrom-Json } catch { return $null }
    if ($l.kind -ne 'server') { return $null }
    $p = Get-Process -Id ([int]$l.pid) -ErrorAction SilentlyContinue
    if ($p -and $p.ProcessName -eq [IO.Path]::GetFileNameWithoutExtension($c.exe)) { return $p }
    return $null
}

# Is a Start Server window (or the start with Windows) keeping this world running, also between two tries of the server?
function Is-Kept($c) {
    $m = $null
    try { if (-not [Threading.Mutex]::TryOpenExisting("Global\ProjectColonyHost-$($c.world)", [ref]$m)) { return $false } } catch { return $true }   # (it is there, but another user's)
    $m.Dispose()
    return $true
}
# Ask the server, and whatever keeps it running, to stop: both look for this file.
function Stop-File($c) { return Join-Path (Join-Path $Worlds $c.world) 'server.stop' }

# Wait for a process to end. Without administrator rights Windows may not let us wait for one started with them: look then.
function Has-Ended($p, [int]$sec) {
    try { return $p.WaitForExit($sec * 1000) } catch { }
    for ($i = 0; $i -lt $sec; $i++) { if (-not (Get-Process -Id $p.Id -ErrorAction SilentlyContinue)) { return $true }; Start-Sleep 1 }
    return $false
}

function Last-Line([string]$file, [string]$pattern) {
    if (-not $file -or -not (Test-Path -LiteralPath $file)) { return '' }
    $m = Select-String -LiteralPath $file -Pattern $pattern | Select-Object -Last 1
    if ($m) { return $m.Line.Trim() }
    return ''
}

# A log the running server is writing takes at most about $MaxLog on the disk: past that, everything but its first MB and
# its newest quarter is emptied. The server keeps the file open, so the file can not be cut or replaced: Windows takes
# the space of the emptied middle back instead (a sparse file), and the server never notices.
function Limit-Log([string]$file) {
    try {
        $fs = [IO.File]::Open($file, 'Open', 'ReadWrite', 'ReadWrite')
        try {
            $done = [long]0
            if ($script:Emptied.ContainsKey($file)) { $done = $script:Emptied[$file] }
            $from = [Math]::Max([long]1MB, $done)
            $to = $fs.Length - [long]($MaxLog / 4)
            if ($fs.Length - $done -le $MaxLog -or $to -le $from) { return }
            if (-not ('Colony.Disk' -as [type])) {
                Add-Type -Namespace Colony -Name Disk -MemberDefinition '[DllImport("kernel32.dll", SetLastError = true)] public static extern bool DeviceIoControl(Microsoft.Win32.SafeHandles.SafeFileHandle h, uint code, long[] a, int an, IntPtr b, int bn, out int got, IntPtr o);'
            }
            $got = 0
            $ok = [Colony.Disk]::DeviceIoControl($fs.SafeFileHandle, 0x900C4, $null, 0, [IntPtr]::Zero, 0, [ref]$got, [IntPtr]::Zero)       # FSCTL_SET_SPARSE
            if ($ok) { $ok = [Colony.Disk]::DeviceIoControl($fs.SafeFileHandle, 0x980C8, [long[]]@($from, $to), 16, [IntPtr]::Zero, 0, [ref]$got, [IntPtr]::Zero) }   # FSCTL_SET_ZERO_DATA
            if (-not $ok) { throw "Windows error $([Runtime.InteropServices.Marshal]::GetLastWin32Error())" }
            $script:Emptied[$file] = $to
            Say "The log $(Split-Path -Leaf $file) got very long: emptied the middle of it."
        } finally { $fs.Dispose() }
    } catch {
        if (-not $script:LimitSaid) { $script:LimitSaid = $true; Say "Could not shorten $(Split-Path -Leaf $file): $($_.Exception.Message)" }
    }
}
$script:Emptied = @{}
$script:LimitSaid = $false

# Did the world reach the disk when the server ended? It ends the same way when the save failed (a full disk), and then
# its log may miss the reason too, so the world's own file has to be new.
function Saved-Since($c, [datetime]$from) {
    $f = Get-Item -LiteralPath (Join-Path (Join-Path $Worlds $c.world) 'world.json') -ErrorAction SilentlyContinue
    return [bool]($f -and $f.LastWriteTime -ge $from.AddSeconds(-3) -and -not (Last-Line (Newest-Log) 'world NOT saved'))
}
function Not-Saved($c) {
    $f = Get-Item -LiteralPath (Join-Path (Join-Path $Worlds $c.world) 'world.json') -ErrorAction SilentlyContinue
    $when = if ($f) { 'The last good save is from {0:yyyy-MM-dd HH:mm}.' -f $f.LastWriteTime } else { '' }
    return "Stopped, but the world was NOT saved. $when Is the disk full? Make room on it before you start the server again."
}

# '' or what to do about a disk with hardly any room left: on a full one the world can not be saved.
function Low-Disk {
    try { $d = New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($Worlds)); $mb = [int][Math]::Floor($d.AvailableFreeSpace / 1MB) } catch { return '' }
    if ($mb -ge $LowDisk) { return '' }
    return "The disk $($d.Name) is almost full: $mb MB left. Delete something big, or the world can not be saved."
}

function Newest-Log {
    $f = Get-ChildItem -LiteralPath $LogDir -Filter 'server-*.log' -ErrorAction SilentlyContinue | Where-Object { $_.Name -notlike '*.err.log' } |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($f) { return $f.FullName }
    return ''
}

function Start-Host {
    $c = Get-Setup $false
    $made = $false
    # (refused = it is there, started with administrator rights this window does not have)
    try { $mutex = New-Object System.Threading.Mutex($true, "Global\ProjectColonyHost-$($c.world)", [ref]$made) } catch { $made = $false }
    if (-not $made) { Say 'The server is already being kept running (another window, or the start with Windows). Use Status.cmd to see it.'; return 0 }
    try {
        # Keep the PC awake while this runs (the screen may still turn off).
        Add-Type -Namespace Colony -Name Power -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint f);'
        [void][Colony.Power]::SetThreadExecutionState([uint32]2147483649)
        $wait = 5
        while ($true) {
            $began = Get-Date
            $p = Get-Server $c
            if ($p) {
                Say "The server is already running (process $($p.Id)). Watching it."
                $log = Newest-Log
                while (-not $p.WaitForExit(10000)) {
                    if ($log) { Limit-Log $log; Limit-Log ($log -replace '\.log$', '.err.log') }
                }
                $p.WaitForExit()
                $code = if (Last-Line $log 'COLONY SERVER STOPPED') { 0 } else { -1 }
            } else {
                $log = Join-Path $LogDir ('server-{0}.log' -f (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'))
                $err = $log -replace '\.log$', '.err.log'
                Say "Starting the server (world $($c.world))..."
                $opts = @('--headless', '--', '--server', ('"{0}"' -f $c.world), "--port=$($c.port)")
                if ($c.address) { $opts += "--address=$($c.address)" }
                else { Say 'Tip: no join address is set, so the server can not check that a join was meant for this server. Friends can still join. To set it, run Change Game Or World.cmd.' }
                if ($c.oldKeys) { $opts += "--old-keys=$($c.oldKeys)" }
                $p = Start-Process -FilePath $c.exe -ArgumentList $opts `
                    -WorkingDirectory (Game-Folder $c) -RedirectStandardOutput $log -RedirectStandardError $err -WindowStyle Hidden -PassThru
                [void]$p.Handle     # (without this Windows PowerShell forgets the exit code)
                $told = $false
                $n = 0
                $low = $false
                while (-not $p.WaitForExit(1000)) {
                    $n++
                    if ($n % 10 -eq 0) { Limit-Log $log; Limit-Log $err }
                    if ($n % 10 -eq 1) { $full = Low-Disk; if ($full -and -not $low) { Say $full }; $low = [bool]$full }
                    if (-not $told) {
                        $ready = Last-Line $log 'COLONY SERVER READY'
                        if ($ready -match 'code=(\S+)') { $told = $true; Say "The server is up. Invite code: $($Matches[1])"
                            # (the game shares this window's console, so Windows ends it together with the window)
                            if (-not $Unattended) { Write-Host 'Leave this window open: closing it stops the server without saving. To stop, use Stop Server.cmd.' } }
                    }
                }
                $p.WaitForExit()
                $code = $p.ExitCode
                Get-ChildItem -LiteralPath $LogDir -Filter 'server-*.log' | Sort-Object LastWriteTime -Descending | Select-Object -Skip (2 * $KeepLogs) | Remove-Item -ErrorAction SilentlyContinue
            }
            if ($code -eq 0) {
                if (Saved-Since $c (Get-Date).AddSeconds(-30)) { Say 'The server saved and stopped.' } else { Say (Not-Saved $c) }
                return 0
            }
            if ($code -ge 2 -and $code -le 4) {
                # It said why it can not start (the world is open in the game, the port is taken, ...): try again by itself.
                $why = Get-Content -LiteralPath $log -ErrorAction SilentlyContinue | Where-Object { $_.Trim() } | Select-Object -Last 1
                Say "The server can not start: $why"
                $wait = 30
                Say "Trying again in $wait seconds. To give up, close this window."
            } else {
                if (((Get-Date) - $began).TotalSeconds -gt 120) { $wait = 5 } else { $wait = [Math]::Min(60, $wait * 2) }
                Say "The server stopped unexpectedly (code $code). Starting it again in $wait seconds; up to about 3 minutes of play may be lost. To stop for good, close this window."
            }
            for ($until = (Get-Date).AddSeconds($wait); (Get-Date) -lt $until; Start-Sleep -Milliseconds 500) {
                $f = Get-Item -LiteralPath (Stop-File $c) -ErrorAction SilentlyContinue
                if ($f -and $f.LastWriteTime -ge $began) { Remove-Item -LiteralPath $f.FullName; Say 'Stopped, as asked. The server is not started again.'; return 0 }
            }
        }
    } finally { $mutex.ReleaseMutex(); $mutex.Dispose() }
}

function Stop-Host {
    $c = Read-Config
    if ($null -eq $c) { Write-Host 'No server was ever set up here.'; return 0 }
    $p = Get-Server $c
    if (-not $p) {
        if (-not (Is-Kept $c)) { Write-Host 'The server is not running.'; return 0 }
        Write-Host 'The server is not up, but it keeps trying to start. Stopping that...'
        for ($i = 0; $i -lt 60 -and -not $p; $i++) {
            Set-Content -LiteralPath (Stop-File $c) '' -Encoding ASCII     # (again each time: a server that just starts removes it)
            Start-Sleep 1
            if (-not (Is-Kept $c)) { Write-Host 'Stopped. It will not start again by itself now.'; return 0 }
            $p = Get-Server $c
        }
        if (-not $p) { Write-Host 'It still keeps trying after a minute. Close its window, or restart the PC.'; return 1 }
    }
    $asked = Get-Date
    Set-Content -LiteralPath (Stop-File $c) '' -Encoding ASCII
    Write-Host 'Asking the server to save and stop...'
    if (Has-Ended $p 60) {
        if (Saved-Since $c $asked) { Write-Host 'Stopped. The world is saved.'; return 0 }
        Write-Host (Not-Saved $c)
        return 1
    }
    Write-Host 'It has not stopped after a minute, and it is still running.'
    Write-Host 'Is the game v0.2.11 or older? That one can only be stopped in the game: join the server, press Esc, Stop server & Leave.'
    Write-Host 'If not, look at the newest file in the logs folder.'
    return 1
}

function Get-Backups($c) {
    $d = Join-Path (Join-Path $Worlds $c.world) 'backups'
    if (-not (Test-Path -LiteralPath $d)) { return @() }
    return @(Get-ChildItem -LiteralPath $d -Directory | Where-Object { $_.Name -match '^\d{4}-\d\d-\d\d_\d\d-\d\d-\d\d$' } | Sort-Object Name -Descending)
}

function Show-Status {
    $c = Read-Config
    if ($null -eq $c) { Write-Host 'No server was ever set up here. Run Start Server.cmd.'; return 1 }
    $p = Get-Server $c
    if ($p) {
        $since = $p.StartTime       # (empty without administrator rights, when Windows started the server: its log knows)
        if (-not $since) { $since = (Get-Item -LiteralPath (Newest-Log)).CreationTime }
        Write-Host ("RUNNING since {0:yyyy-MM-dd HH:mm}, {1} MB of memory" -f $since, [int]($p.WorkingSet64 / 1MB))
        # The world's own file has the code of now: a ban, or the admin's New code, changes it while the server runs.
        $code = ''
        try { $code = [string](Get-Content -LiteralPath (Join-Path (Join-Path $Worlds $c.world) 'mp.json') -Raw -Encoding UTF8 | ConvertFrom-Json).code } catch { }
        if (-not $code -and (Last-Line (Newest-Log) 'COLONY SERVER (READY|NEW CODE)') -match 'code=(\S+)') { $code = $Matches[1] }
        if ($code) { Write-Host "Invite code: $code" }
    } else { Write-Host 'NOT RUNNING' }
    $b = Get-Backups $c
    Write-Host "World: $($c.world)"
    Write-Host "Address: $(if ($c.address) { $c.address } else { 'none set' })"
    $f = Get-Item -LiteralPath (Join-Path (Join-Path $Worlds $c.world) 'world.json') -ErrorAction SilentlyContinue
    if ($f) { Write-Host ('Last saved: {0:yyyy-MM-dd HH:mm}' -f $f.LastWriteTime) }
    $full = Low-Disk
    if ($full) { Write-Host $full }
    $old = Last-Line (Newest-Log) 'still on an old player key'
    if ($old) { Write-Host ('At the last start, ' + ($old -replace '^Project Colony server: ', '')) }
    Write-Host "Backups: $($b.Count)"
    $b | Select-Object -First 5 | ForEach-Object { Write-Host "  $($_.Name)" }
    if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) { Write-Host 'Starts with Windows: yes' } else { Write-Host 'Starts with Windows: no' }
    return 0
}

function Restore-Backup {
    $c = Get-Setup $false
    if ((Get-Server $c) -or (Is-Kept $c)) { Write-Host 'The server is running. Stop it first (Stop Server.cmd), then try again.'; return 1 }
    $name = $Backup
    if (-not $name) {
        $all = Get-Backups $c
        if ($all.Count -eq 0) { Write-Host 'There are no backups yet.'; return 1 }
        $name = (Pick 'Go back to which backup? (date_time, newest first)' $all { param($b) $b.Name }).Name
    }
    $log = Join-Path $LogDir 'restore.log'
    $p = Start-Process -FilePath $c.exe -ArgumentList @('--headless', '--', '--server', ('"{0}"' -f $c.world), "--restore=$name") `
        -WorkingDirectory (Game-Folder $c) -RedirectStandardOutput $log -RedirectStandardError ($log -replace '\.log$', '.err.log') -WindowStyle Hidden -PassThru
    [void]$p.Handle
    $p.WaitForExit()
    if ($p.ExitCode -eq 0 -and (Last-Line $log 'COLONY SERVER RESTORED') -match 'backup=(\S+) kept=(\S+)') {
        Say "Restored $($Matches[1]). The world as it was before is kept as backup $($Matches[2])."
        Write-Host 'Now start the server again (Start Server.cmd).'
        return 0
    }
    Write-Host 'Nothing was changed:'
    Get-Content -LiteralPath $log | Where-Object { $_.Trim() } | Select-Object -Last 2 | Write-Host
    return 1
}

function Set-AtBoot([bool]$on) {
    $me = [Security.Principal.WindowsIdentity]::GetCurrent()
    if (-not $User) { $script:User = $me.Name }
    if ($on) { [void](Get-Setup $false) }
    if (-not ([Security.Principal.WindowsPrincipal]$me).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Write-Host 'Windows will ask for permission.'
        $what = if ($on) { '-AtBoot' } else { '-NotAtBoot' }
        $p = Start-Process powershell.exe -Verb RunAs -Wait -PassThru -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "{0}" {1} -Unattended -User "{2}"' -f $PSCommandPath, $what, $User)
        $there = [bool](Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue)
        if ($there -eq $on) { Write-Host 'Done.'; return 0 }
        Write-Host 'That did not work (was the permission given?).'
        return 1
    }
    if (-not $on) {
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
        Write-Host 'The server no longer starts with Windows.'
        return 0
    }
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -WorkingDirectory $Here `
        -Argument ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}" -Unattended' -f $PSCommandPath)
    $trigger = New-ScheduledTaskTrigger -AtStartup
    $trigger.Delay = 'PT30S'
    $set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -MultipleInstances IgnoreNew `
        -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 10 -RestartInterval (New-TimeSpan -Minutes 1)
    # S4U: runs as you without anyone signed in, and without storing your password.
    $who = New-ScheduledTaskPrincipal -UserId $User -LogonType S4U -RunLevel Limited
    [void](Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Settings $set -Principal $who -Force)
    Write-Host 'The server now starts with Windows, about half a minute after the PC turns on.'
    return 0
}

[void]([IO.Directory]::CreateDirectory($LogDir))
$rc = 0
try {
    if ($Stop) { $rc = Stop-Host }
    elseif ($Status) { $rc = Show-Status }
    elseif ($Restore) { $rc = Restore-Backup }
    elseif ($AtBoot) { $rc = Set-AtBoot $true }
    elseif ($NotAtBoot) { $rc = Set-AtBoot $false }
    elseif ($Setup) { [void](Get-Setup (-not ($Address -or $OldKeys))); Write-Host 'Saved. It counts from the next start of the server.' }
    else { $rc = Start-Host }
} catch {
    Say "Problem: $($_.Exception.Message)"
    $rc = 1
}
exit $rc
