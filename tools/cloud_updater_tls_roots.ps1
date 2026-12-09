# Root-store helper for tools/cloud_updater_tls_win.sh (cloudtest --os windows, run elevated with pwsh). Never run it on a
# real machine: "strip" deletes trusted roots from the Windows store.
#   report  <chainDir>            which store holds each CA the served chains need, and whether Godot's view has it
#   strip   <chainDir> <saveDir>  delete those CAs from LocalMachine Root + AuthRoot (saved to <saveDir>/<store>_<thumb>.cer),
#                                 turn automatic root update off (DisableRootAutoUpdate policy + hosts block)
#   authroot <saveDir>            put the saved CAs back into LocalMachine\AuthRoot only (where Windows' automatic root
#                                 update installs third-party roots)
#   restore <saveDir>             put every saved CA back into the store it came from, root update back on
# <chainDir> holds <host>_<n>.pem, one served certificate each (openssl s_client -showcerts). A CA "is needed" when its
# Subject is the Issuer of a served certificate, or the Subject of a served CA certificate (a cross-signed copy of a root).
param([string]$Action, [string]$ChainDir = "", [string]$SaveDir = "")
$ErrorActionPreference = "Continue"

# Exactly what Godot 4.7.2 trusts on Windows: OS_Windows::get_system_ca_certificates() = CertOpenSystemStoreA(0, "ROOT")
# enumerated, minus certificates with CERT_DISALLOWED_FILETIME_PROP_ID in the past (not checked here).
Add-Type -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class GodotView {
	[DllImport("crypt32.dll", CharSet = CharSet.Ansi, SetLastError = true)]
	static extern IntPtr CertOpenSystemStoreA(IntPtr hProv, string name);
	[DllImport("crypt32.dll", SetLastError = true)]
	static extern IntPtr CertEnumCertificatesInStore(IntPtr store, IntPtr prev);
	[DllImport("crypt32.dll", SetLastError = true)]
	static extern bool CertCloseStore(IntPtr store, uint flags);
	public static List<string> Thumbprints() {
		var outList = new List<string>();
		IntPtr store = CertOpenSystemStoreA(IntPtr.Zero, "ROOT");
		if (store == IntPtr.Zero) return outList;
		IntPtr cur = CertEnumCertificatesInStore(store, IntPtr.Zero);
		while (cur != IntPtr.Zero) {
			var c = new System.Security.Cryptography.X509Certificates.X509Certificate2(cur);
			outList.Add(c.Thumbprint);
			cur = CertEnumCertificatesInStore(store, cur);
		}
		CertCloseStore(store, 0);
		return outList;
	}
}
"@

function Set-InStore([string]$store, $cert, [bool]$add) {
	$parts = $store.Split("\")
	$st = [System.Security.Cryptography.X509Certificates.X509Store]::new($parts[1], $parts[0])
	$st.Open("ReadWrite")
	if ($add) { $st.Add($cert) } else { $st.Remove($cert) }
	$st.Close()
}
function Read-Cer($path) { return [System.Security.Cryptography.X509Certificates.X509Certificate2]::new([IO.File]::ReadAllBytes($path)) }

$Stores = @("LocalMachine\Root", "LocalMachine\AuthRoot", "CurrentUser\Root", "CurrentUser\AuthRoot")

function Get-Needed {
	$names = @{}
	foreach ($f in Get-ChildItem $ChainDir -Filter *.pem | Sort-Object Name) {
		$b64 = (Get-Content $f.FullName | Where-Object { $_ -notmatch "^-----" }) -join ""
		$c = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new([Convert]::FromBase64String($b64))
		$isLeaf = $f.BaseName.EndsWith("_0")
		"  served $($f.BaseName): $($c.Subject)  <-  $($c.Issuer)  ($($c.Thumbprint))" | Write-Output
		$names[$c.Issuer] = 1
		if (-not $isLeaf) { $names[$c.Subject] = 1 }
	}
	return $names
}

function Find-Matches($names) {
	$found = @()
	foreach ($s in $Stores) {
		foreach ($c in Get-ChildItem "Cert:\$s" -ErrorAction SilentlyContinue) {
			if ($names.ContainsKey($c.Subject)) {
				$found += [pscustomobject]@{ Store = $s; Thumb = $c.Thumbprint; Subject = $c.Subject; Cert = $c }
			}
		}
	}
	return $found
}

function Show-Report {
	$names = @{}
	$lines = Get-Needed
	foreach ($l in $lines) { if ($l -is [string]) { Write-Output $l } elseif ($l -is [hashtable]) { $names = $l } }
	$godot = [GodotView]::Thumbprints()
	$counts = ($Stores | ForEach-Object { "$_=" + @(Get-ChildItem "Cert:\$_" -ErrorAction SilentlyContinue).Count }) -join " "
	Write-Output "  store sizes: $counts; Godot's view (CertOpenSystemStoreA ROOT)=$($godot.Count)"
	foreach ($n in $names.Keys | Sort-Object) {
		$m = @(Find-Matches @{ $n = 1 })
		$where = if ($m.Count -eq 0) { "NOWHERE" } else { ($m | ForEach-Object { "$($_.Store):$($_.Thumb.Substring(0, 8))" }) -join ", " }
		$inGodot = @($m | Where-Object { $godot -contains $_.Thumb }).Count
		Write-Output "  CA $n -> $where; in Godot's view: $inGodot"
	}
	$p = Get-ItemProperty "HKLM:\SOFTWARE\Policies\Microsoft\SystemCertificates\AuthRoot" -ErrorAction SilentlyContinue
	Write-Output "  DisableRootAutoUpdate=$($p.DisableRootAutoUpdate)"
}

switch ($Action) {
	"report" { Show-Report }
	"strip" {
		$names = (Get-Needed)[-1]
		New-Item -ItemType Directory -Force $SaveDir | Out-Null
		# Policy first, so nothing can fetch a root back while we work.
		New-Item -Force "HKLM:\SOFTWARE\Policies\Microsoft\SystemCertificates\AuthRoot" | Out-Null
		Set-ItemProperty "HKLM:\SOFTWARE\Policies\Microsoft\SystemCertificates\AuthRoot" -Name DisableRootAutoUpdate -Value 1 -Type DWord
		Add-Content "$env:WINDIR\System32\drivers\etc\hosts" "`n127.0.0.1 ctldl.windowsupdate.com`n127.0.0.1 www.download.windowsupdate.com # tls-ca probe"
		foreach ($m in Find-Matches $names) {
			$tag = $m.Store.Replace("\", "_")
			[IO.File]::WriteAllBytes((Join-Path $SaveDir "$($tag)_$($m.Thumb).cer"), $m.Cert.RawData)
			if ($m.Store.StartsWith("LocalMachine")) {
				Set-InStore $m.Store $m.Cert $false
				Write-Output "  removed $($m.Store) $($m.Thumb) $($m.Subject)"
			}
		}
		$left = @(Find-Matches $names)
		Write-Output "  left after strip: $($left.Count) $(($left | ForEach-Object { "$($_.Store):$($_.Thumb.Substring(0, 8))" }) -join ', ')"
	}
	"authroot" {
		foreach ($f in Get-ChildItem $SaveDir -Filter "LocalMachine_*.cer") {
			Set-InStore "LocalMachine\AuthRoot" (Read-Cer $f.FullName) $true
			Write-Output "  added to LocalMachine\AuthRoot: $($f.Name)"
		}
	}
	"unauthroot" {
		foreach ($f in Get-ChildItem $SaveDir -Filter "LocalMachine_*.cer") {
			Set-InStore "LocalMachine\AuthRoot" (Read-Cer $f.FullName) $false
		}
	}
	"restore" {
		foreach ($f in Get-ChildItem $SaveDir -Filter "LocalMachine_*.cer") {
			$store = "LocalMachine\" + $f.BaseName.Split("_")[1]
			Set-InStore $store (Read-Cer $f.FullName) $true
		}
		Remove-ItemProperty "HKLM:\SOFTWARE\Policies\Microsoft\SystemCertificates\AuthRoot" -Name DisableRootAutoUpdate -ErrorAction SilentlyContinue
		$h = Get-Content "$env:WINDIR\System32\drivers\etc\hosts" | Where-Object { $_ -notmatch "tls-ca probe" -and $_ -notmatch "^127\.0\.0\.1 ctldl\.windowsupdate\.com$" }
		Set-Content "$env:WINDIR\System32\drivers\etc\hosts" $h
		Write-Output "  restored $(@(Get-ChildItem $SaveDir -Filter 'LocalMachine_*.cer').Count) CA(s); root update policy cleared"
	}
}
