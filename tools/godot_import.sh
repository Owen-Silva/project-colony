#!/usr/bin/env bash
# Import a Godot project tree and CHECK it. Godot 4.7.2 `--import` crashes at random (exit 134), sometimes with files
# missing; a tree with missing files runs a different game, so its numbers and shots mean nothing.
#   bash tools/godot_import.sh <godot> [<tree>] [<log file>] || exit 1        (tree default ".", log default: none kept)
# Up to 3 tries (the last one from an empty .godot). Good = exit 0 AND every file the tree's *.import files name exists.
# Prints "RETRY: ..." for each try that is not the last, then: IMPORT OK|BAD tree=<tree> tries=<n> exit=<rc> files=<n> missing=<n> [first=<file>] [why=<log line>]
# Each try has a time limit (IMPORT_TIMEOUT seconds, default 600). Exit 0 = OK, 1 = still broken. The log file holds every try. Same check as tools/cloud_look_bench.sh import_side.
set -u
G=${1:?usage: godot_import.sh <godot> [<tree>] [<log file>]}
T=${2:-.}
LOG=${3:-}
[ -n "$LOG" ] || { LOG=$(mktemp); trap 'rm -f "$LOG"' EXIT; }
mkdir -p "$(dirname "$LOG")"
: >"$LOG"
LIMIT=""
if command -v timeout >/dev/null 2>&1; then
	LIMIT="timeout ${IMPORT_TIMEOUT:-600}"
elif [ -f tools/try_twice.sh ]; then   # macOS has no `timeout`; the tries are counted here, so the limit only
	LIMIT="bash tools/try_twice.sh ${IMPORT_TIMEOUT:-600} Import --once --"
fi
wanted() {   # the imported files this tree needs, one per line (a copy without .git: every *.import outside .godot)
	(cd "$T" && { git ls-files -z '*.import' 2>/dev/null | grep -qz . && git ls-files -z '*.import' || find . -path ./.godot -prune -o -name '*.import' -print0; } |
		xargs -0 -r grep -h '^path=' | tr -d '\r' | sed -E 's#^path="res://(.*)"$#\1#')
}
for try in 1 2 3; do
	[ "$try" = 3 ] && rm -rf "$T/.godot"
	echo "== import try $try" >>"$LOG"
	$LIMIT "$G" --headless --path "$T" --import >>"$LOG" 2>&1
	rc=$?
	want=$(wanted)
	miss=$(printf '%s\n' "$want" | while read -r f; do [ -z "$f" ] || [ -s "$T/$f" ] || echo "$f"; done)
	files=$(printf '%s' "$want" | grep -c .)
	n=$(printf '%s' "$miss" | grep -c .)
	line="tree=$T tries=$try exit=$rc files=$files missing=$n"
	if [ "$rc" = 0 ] && [ "$n" = 0 ]; then
		echo "IMPORT OK $line"
		exit 0
	fi
	why="ended with exit code $rc, $n files missing"
	[ "$rc" = 124 ] && why="was not done after ${IMPORT_TIMEOUT:-600} seconds and was stopped"
	[ "$try" = 3 ] || echo "RETRY: The import $why. Trying it again."
done
echo "IMPORT BAD $line$([ "$n" -gt 0 ] && echo " first=$(printf '%s\n' "$miss" | head -1)") why=$(grep -aE 'ERROR|crash|signal' "$LOG" | tail -1 | cut -c1-160)"
exit 1
