# Lane net-fix B8, on a real Windows (no game needed, about 20 s):
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests/test_net_hostlog.ps1
# Limit-Log of tools/host/colony-host.ps1, on a log another program is writing. Judge by "HOSTLOG OK pass=N fail=0".
param([switch]$Write)
if ($Write) {
    $l = 'x' * 1000
    [Console]::Out.WriteLine('FIRST LINE')
    for ($i = 0; $i -lt 12000; $i++) { [Console]::Out.WriteLine("$i $l"); if ($i % 1000 -eq 0) { Start-Sleep -Milliseconds 300 } }
    [Console]::Out.WriteLine('LAST LINE')
    exit 0
}
$ErrorActionPreference = 'Stop'
$pass = 0; $fail = 0
function Check([string]$what, [bool]$ok, [string]$detail = '') {
    if ($ok) { $script:pass++; Write-Host "HOSTLOG ok    $what" } else { $script:fail++; Write-Host "HOSTLOG FAIL  $what  $detail" }
}
$kit = Join-Path (Split-Path -Parent $PSScriptRoot) 'tools\host\colony-host.ps1'
$errs = $null; $toks = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($kit, [ref]$toks, [ref]$errs)
Check 'the host script parses' (@($errs).Count -eq 0) "$errs"
$fn = $ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Limit-Log' }, $true)
Check 'both logs are watched, started here or found running' ([regex]::Matches($ast.Extent.Text, 'Limit-Log \$err|Limit-Log \(\$log').Count -eq 2)
$script:Emptied = @{}; $script:LimitSaid = $false; $script:said = @(); $MaxLog = 4MB
function Say([string]$m) { $script:said += $m }
Invoke-Expression $fn.Extent.Text
Add-Type -Namespace HostLog -Name Disk -MemberDefinition '[DllImport("kernel32.dll", CharSet = CharSet.Unicode)] public static extern uint GetCompressedFileSizeW(string f, out uint hi);'
function On-Disk([string]$f) { $hi = [uint32]0; $lo = [HostLog.Disk]::GetCompressedFileSizeW($f, [ref]$hi); return [int64]$hi * 4294967296 + $lo }
$dir = Join-Path ([IO.Path]::GetTempPath()) ('hostlog-' + [guid]::NewGuid().ToString('N'))
[void](New-Item -ItemType Directory $dir)
$log = Join-Path $dir 'server-test.log'
try {
    $p = Start-Process powershell.exe -PassThru -WindowStyle Hidden -RedirectStandardOutput $log -RedirectStandardError "$log.err" `
        -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "{0}" -Write' -f $PSCommandPath)
    [void]$p.Handle
    $most = 0
    while (-not $p.WaitForExit(200)) { Limit-Log $log; $most = [Math]::Max($most, (On-Disk $log)) }
    $p.WaitForExit()
    Check 'the writer never noticed' ($p.ExitCode -eq 0) "exit $($p.ExitCode)"
    Check 'it wrote about 12 MB' ((Get-Item $log).Length -gt 11MB) "$((Get-Item $log).Length)"
    Check 'the disk never held much more than the cap' ($most -gt 0 -and $most -lt 8MB) "$most"
    Check 'the first and the last line are there' ((Get-Content $log -TotalCount 1) -eq 'FIRST LINE' -and (Select-String -Path $log -Pattern '^LAST LINE$')) ''
    Check 'it said so, and no trouble' ($said.Count -ge 1 -and -not $script:LimitSaid) ($said -join ' / ')
    $n = $said.Count; Limit-Log (Join-Path $dir 'nothing.log'); Limit-Log (Join-Path $dir 'nothing.log')
    Check 'a log that is not there is said once' ($said.Count -eq $n + 1) ''
} finally { Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue }
if ($fail) { Write-Host "HOSTLOG BAD pass=$pass fail=$fail"; exit 1 }
Write-Host "HOSTLOG OK pass=$pass fail=0"
