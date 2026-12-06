# Perf gate, windowed part (perf lane, 2026-12-05). One command, run on the laptop before a merge:
#   powershell -NoProfile -File tools/perf_gate.ps1 [-Zooms 2,0.5,0.25] [-Secs 40] [-Path <worktree>]
# Runs `--seed=77 --bench=<Secs> --bench-zoom=Z` per zoom (windowed, one at a time), prints avg / 1%-low /
# worst / p99 per zoom plus the other Godot processes running, then one line:  PERF GATE: PASS|FAIL (...)
# Thresholds = Owen's floor (DESIGN.md frame-rate row): 2x avg >= 200 and 1%-low >= 100; every zoom 1%-low >= 90.
# A zoom that misses is re-run once (the laptop's run-to-run noise is +-10%); it fails only if both runs miss.
# Refuses to run (exit 3) with < 3.3 GB free RAM, or while any other WINDOWED Godot runs (Owen's game: measuring
# would make it stutter and skew the numbers). Closes only the PIDs it started.
param(
	[double[]]$Zooms = @(2, 0.5, 0.25),
	[int]$Secs = 40,
	[string]$Path = (Split-Path -Parent $PSScriptRoot),
	[double]$MinAvg2x = 200,
	[double]$MinLow2x = 100,
	[double]$MinLow = 90
)
$G = "C:\Users\owens\AppData\Local\Microsoft\WinGet\Packages\GodotEngine.GodotEngine_Microsoft.Winget.Source_8wekyb3d8bbwe\Godot_v4.7.2-stable_win64_console.exe"
$logDir = Join-Path $env:TEMP "colony_perf_gate"
New-Item -ItemType Directory -Force $logDir | Out-Null

function Get-Guard {
	$free = (Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1MB
	$gd = @(Get-CimInstance Win32_Process -Filter "Name like 'Godot%'")
	$win = @($gd | Where-Object { $_.CommandLine -notmatch '--headless' })
	return @{ free = $free; all = $gd.Count; win = $win }
}

function Invoke-Bench([double]$z, [int]$try) {
	$guard = Get-Guard
	if ($guard.free -lt 3.3) { Write-Output ("REFUSED: {0:N1} GB free RAM (< 3.3)" -f $guard.free); exit 3 }
	if ($guard.win.Count -gt 0) { Write-Output ("REFUSED: windowed Godot running (PID " + (($guard.win | ForEach-Object { $_.ProcessId }) -join ',') + ")"); exit 3 }
	$out = Join-Path $logDir ("z{0}_{1}.log" -f $z, $try)
	$p = Start-Process -FilePath $G -ArgumentList "--path `"$Path`" --seed=77 --bench=$Secs --bench-zoom=$z" `
		-RedirectStandardOutput $out -RedirectStandardError "$out.err" -PassThru -WindowStyle Hidden
	Start-Sleep -Milliseconds 1500
	$kids = @(Get-CimInstance Win32_Process -Filter "ParentProcessId=$($p.Id)" | ForEach-Object { $_.ProcessId })
	if (-not $p.WaitForExit(($Secs + 30) * 1000)) {
		foreach ($k in $kids) { Stop-Process -Id $k -Force -ErrorAction SilentlyContinue }
		Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
	}
	$r = Select-String -Path $out -Pattern '^BENCH result:' | Select-Object -First 1
	$d = Select-String -Path $out -Pattern '^BENCH dist ms:' | Select-Object -First 1
	if ($null -eq $r) { return @{ ok = $false; z = $z; text = "no BENCH result (see $out.err)" } }
	$m = [regex]::Match($r.Line, 'avg_fps=([\d.]+) low1_fps=([\d.]+) worst_frame_ms=([\d.]+)')
	$p99 = if ($d) { [regex]::Match($d.Line, 'p99=([\d.]+)').Groups[1].Value } else { "?" }
	$avg = [double]$m.Groups[1].Value; $low = [double]$m.Groups[2].Value; $worst = [double]$m.Groups[3].Value
	$pass = $low -ge $MinLow
	if ($z -eq 2) { $pass = $avg -ge $MinAvg2x -and $low -ge $MinLow2x }
	return @{ ok = $pass; z = $z; text = ("zoom {0,-5} avg {1,6:N1}  1%-low {2,6:N1}  worst {3,6:N2} ms  p99 {4} ms  (other Godot processes: {5})" -f $z, $avg, $low, $worst, $p99, $guard.all) }
}

$fails = @()
foreach ($z in $Zooms) {
	$res = Invoke-Bench $z 1
	Write-Output $res.text
	if (-not $res.ok) {
		$res = Invoke-Bench $z 2
		Write-Output ("  re-run: " + $res.text)
		if (-not $res.ok) { $fails += "$($z)x" }
	}
}
if ($fails.Count -eq 0) {
	Write-Output "PERF GATE: PASS (2x avg >= $MinAvg2x, 2x 1%-low >= $MinLow2x, every zoom 1%-low >= $MinLow)"
	exit 0
}
Write-Output ("PERF GATE: FAIL at " + ($fails -join ', ') + " (2x avg >= $MinAvg2x, 2x 1%-low >= $MinLow2x, every zoom 1%-low >= $MinLow)")
exit 1
