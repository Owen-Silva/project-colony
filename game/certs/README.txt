ca-bundle.crt: the updater's fallback root CAs (game/updater.gd, CA_BUNDLE).

Used only when a TLS handshake with the Windows/macOS system roots fails (a fresh Windows
install fills its ROOT store lazily, so GitHub's root can be missing; Godot reads that store
as-is). Verification stays on: these are just the trusted roots, Mozilla's list.

Source: Godot 4.7.2-stable thirdparty/certs/ca-bundle.crt
  = Mozilla CA list via https://github.com/bagder/ca-bundle (git cc4096be), MPL 2.0
  header: "Certificate data from Mozilla as of: Thu Dec  4 09:53:56 2025 GMT", 144 certs
Fetched: 2026-12-09
Refresh: bash tools/refresh_ca_bundle.sh [godot-tag | curl]
