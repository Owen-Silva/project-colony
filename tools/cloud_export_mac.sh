#!/usr/bin/env bash
# macOS release export (GitHub Actions macos-latest; bash 3.2 compatible). Installs the Godot 4.7.2 macOS editor and the
# 4.7.2 macOS export template, imports, exports the "macOS" preset (export_presets.cfg: release, universal x86_64 +
# arm64, pck in Contents/Resources, ad-hoc signed with /usr/bin/codesign, no notarization) to build/Project Colony.app
# (or the path given as $1), then checks the signature and both architectures.
# Prints "EXPORT OK <bytes> <tree sha256>" or "EXPORT BAD". <bytes> = all files in the bundle; <tree sha256> = sha256
# of the sorted "<mode> <sha256>  <path>" list of every file (tools/cloud_export_mac.sh --tree-sha <app> prints the same
# hash for any copy, so the packaged zip can be proved to hold exactly the smoked app). Logs: build/export_mac*
# ($COLONY_EXPORT_LOG = another log prefix).
#
# Runner-only: Godot refuses a universal (arm64) macOS export unless the project imports ETC2/ASTC textures, and
# project.godot leaves that at the desktop default (off). The project has no imported textures, so this script adds
# rendering/textures/vram_compression/import_etc2_astc=true to the RUNNER's project.godot when the line is missing.
#   bash tools/cloud_export_mac.sh [out.app]                        export
#   bash tools/cloud_export_mac.sh --tree-sha <app>                   print the tree hash of an .app
#   bash tools/cloud_export_mac.sh --package <app> <readme> <out.zip>  the release zip: "Project Colony.app" + README.txt
#     (LF) at its root, made with ditto (permissions and the bundle signature survive; no __MACOSX, xattrs or quarantine);
#     prints "PACKAGE OK <bytes> <sha256>". The release workflow and tools/cloud_updater_e2e_mac.sh both use it.
set -u
tree_sha() {   # $1 = .app path
	( cd "$(dirname "$1")" && find "$(basename "$1")" -type f | LC_ALL=C sort | while IFS= read -r f; do
		printf '%s %s\n' "$(stat -f %Lp "$f")" "$(shasum -a 256 "$f")"
	done ) | shasum -a 256 | cut -d' ' -f1
}
tree_bytes() {   # $1 = .app path
	find "$1" -type f -exec stat -f %z {} + | awk '{s += $1} END {print s + 0}'
}
if [ "${1:-}" = "--tree-sha" ]; then
	tree_sha "$2"
	exit 0
fi
if [ "${1:-}" = "--package" ]; then
	ST="$(mktemp -d)"
	ditto "$2" "$ST/Project Colony.app" || { echo "PACKAGE BAD (copy)"; exit 1; }
	tr -d '\r' <"$3" >"$ST/README.txt"
	mkdir -p "$(dirname "$4")" && rm -f "$4"
	ditto -c -k --norsrc --noextattr --noqtn --noacl "$ST" "$4" || { echo "PACKAGE BAD (ditto)"; exit 1; }
	rm -rf "$ST"
	echo "PACKAGE OK $(wc -c <"$4" | tr -d ' ') $(shasum -a 256 "$4" | cut -d' ' -f1)"
	exit 0
fi
OUT="${1:-build/Project Colony.app}"
GD="${COLONY_GD_DIR:-$HOME/colony-gd}"
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
G="$GD/Godot.app/Contents/MacOS/Godot"
TPL="$HOME/Library/Application Support/Godot/export_templates/4.7.2.stable"
LOGP="${COLONY_EXPORT_LOG:-build/export_mac}"   # log prefix
mkdir -p build "$GD" "$TPL" "$(dirname "$OUT")" "$(dirname "$LOGP")"
if [ ! -x "$G" ]; then
	# Downloads, import and export have a time limit and are tried again (tools/try_twice.sh): normal is 25, 80 and 40 seconds.
	bash tools/try_twice.sh 180 "The Godot download" --clear "$GD/g.zip" -- curl -fsSL -o "$GD/g.zip" "$REL/Godot_v4.7.2-stable_macos.universal.zip" || { echo "godot download failed"; echo "EXPORT BAD"; exit 1; }
	ditto -x -k "$GD/g.zip" "$GD" && rm -f "$GD/g.zip"
fi
if [ ! -f "$TPL/macos.zip" ]; then
	bash tools/try_twice.sh 180 "The download of the export templates" --clear "$GD/tpl.zip" -- curl -fsSL -o "$GD/tpl.zip" "$REL/Godot_v4.7.2-stable_export_templates.tpz" || { echo "template download failed"; echo "EXPORT BAD"; exit 1; }
	rm -rf "$GD/tpl" && mkdir -p "$GD/tpl"
	unzip -q "$GD/tpl.zip" "templates/macos.zip" "templates/version.txt" -d "$GD/tpl" || { echo "template unzip failed"; echo "EXPORT BAD"; exit 1; }
	cp "$GD/tpl/templates/macos.zip" "$GD/tpl/templates/version.txt" "$TPL/"
	rm -rf "$GD/tpl" "$GD/tpl.zip"
fi
"$G" --version
ls -la "$TPL"

if ! grep -q '^textures/vram_compression/import_etc2_astc=' project.godot; then
	awk '{print} /^\[rendering\]$/ {print ""; print "textures/vram_compression/import_etc2_astc=true"}' project.godot >project.godot.tmp \
		&& mv project.godot.tmp project.godot
	echo "project.godot (runner only): added textures/vram_compression/import_etc2_astc=true"
fi
grep -n 'config/version\|import_etc2_astc' project.godot

rm -rf "$OUT"
IMPORT_TIMEOUT=300 bash tools/godot_import.sh "$G" . "$LOGP.import.log" || exit 1
bash tools/try_twice.sh 240 "The Mac export" --clear "$OUT" --log "$LOGP.log" -- "$G" --headless --path . --export-release "macOS" "$OUT"
echo "export exit: $?"
grep -iE "error|warn|codesign|sign" "$LOGP.log" | head -20
NAME="$(basename "$OUT" .app)"
BIN="$OUT/Contents/MacOS/Project Colony"
PCK="$OUT/Contents/Resources/Project Colony.pck"
if [ ! -x "$BIN" ] || [ ! -s "$PCK" ]; then
	tail -20 "$LOGP.log"
	ls -R "$OUT" 2>/dev/null | head -30
	echo "EXPORT BAD (no executable or pck in $OUT; bundle name $NAME)"
	exit 1
fi
BAD=0
ARCHS=$(lipo -archs "$BIN")
echo "archs: $ARCHS"
case " $ARCHS " in *" x86_64 "*) ;; *) echo "missing x86_64"; BAD=1 ;; esac
case " $ARCHS " in *" arm64 "*) ;; *) echo "missing arm64"; BAD=1 ;; esac
codesign -dv --verbose=2 "$OUT" >"$LOGP.codesign.txt" 2>&1
cat "$LOGP.codesign.txt"
grep -q '^Signature=adhoc' "$LOGP.codesign.txt" || { echo "not ad-hoc signed"; BAD=1; }
grep -q '^Identifier=software.atlasstudio.projectcolony$' "$LOGP.codesign.txt" || { echo "wrong bundle identifier"; BAD=1; }
codesign --verify --deep --strict --verbose=2 "$OUT" 2>&1 | tail -3
codesign --verify --deep --strict "$OUT" 2>/dev/null || { echo "codesign --verify failed"; BAD=1; }
plutil -p "$OUT/Contents/Info.plist" | grep -E 'CFBundle(Identifier|ShortVersionString|Version|Executable|Name)"|LSMinimumSystemVersion'
if [ "$BAD" != "0" ]; then echo "EXPORT BAD"; exit 1; fi
echo "EXPORT OK $(tree_bytes "$OUT") $(tree_sha "$OUT")"
