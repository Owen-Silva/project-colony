#!/usr/bin/env bash
# Cloud only: parse check of every script changed since $1, or of every script there is ($1 = all), four at a time.
# Ends with 1 (stop there) on an error, on a check that hangs, or when a file gave no answer. Judge by "PARSE CHECK".
# tools/qa/t730/probe.gd is left out of "all": it loads only in the throwaway tree tools/qa/cloud_tick730.sh makes.
set -u
export G=${G:-$PWD/Godot_v4.7.2-stable_linux.x86_64}
bash tools/godot_import.sh "$G" . import.log || exit 1
if [ "$1" = all ]; then L=$(git ls-files '*.gd'); else L=$(git diff --name-only --diff-filter=d "$1" HEAD -- '*.gd') || exit 1; fi
L=$(grep -vx "tools/qa/t730/probe.gd" <<<"$L")
one() {
	local o; o=$(timeout 120 "$G" --headless --path . --check-only -s "$1" 2>&1); local rc=$?
	if [ $rc = 124 ] || grep -qE "SCRIPT ERROR|Parse Error" <<<"$o"; then
		echo "PARSE BAD $1 (exit $rc) $(grep -A2 -E "SCRIPT ERROR|Parse Error" <<<"$o" | head -4 | tr '\n' ' ' | cut -c1-600)"
	else
		echo "PARSE ok $1"
	fi
}
export -f one
xargs -P4 -d '\n' -I{} bash -c 'one "$1"' _ {} <<<"$L" >parse.txt
n=$(grep -c . <<<"$L"); k=$(grep -c "^PARSE ok " parse.txt); b=$(grep -c "^PARSE BAD " parse.txt)
grep "^PARSE BAD " parse.txt
echo "PARSE CHECK files=$n ok=$k bad=$b"
[ "$n" -gt 0 ] && [ "$b" = 0 ] && [ "$k" = "$n" ]
