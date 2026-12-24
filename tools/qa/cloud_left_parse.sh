#!/usr/bin/env bash
# Lane left-fix, cloud only: parse check of every script changed since $1. Ends with 1 (stop there) on an error.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/godot_import.sh "$G" . import.log || exit 1
n=0; b=0
for f in $(git diff --name-only --diff-filter=d "$1" HEAD -- '*.gd'); do
	n=$((n + 1)); o=$(timeout 120 "$G" --headless --path . --check-only -s "$f" 2>&1)
	if echo "$o" | grep -qE "SCRIPT ERROR|Parse Error"; then b=$((b + 1)); echo "PARSE BAD $f"; echo "$o" | grep -A2 -E "SCRIPT ERROR|Parse Error" | head -6; fi
done
echo "PARSE CHECK files=$n bad=$b"
[ "$n" -gt 0 ] && [ "$b" = 0 ]
