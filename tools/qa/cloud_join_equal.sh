#!/usr/bin/env bash
# lane join-hitch, cloud only: tools/qa/join_equal.gd on the base's code and on this code; the "JE" lines must be the
# same. Env: BASE=<commit>, WORLDS="new d15 last" (tools/qa/join_worlds/save_<w>.json.zst), STEPS. Last line: join_equal: ...
set -u
G=$(pwd)/$(ls Godot_v4.7.2-stable_linux.x86_64)
O=$(pwd)/jh_out
B=$(pwd)/../jh_base
mkdir -p "$O"
bash tools/godot_import.sh "$G" . "$O/import.log" || exit 1
git fetch -q --depth 1 origin "$BASE" && git worktree add -q -f --detach "$B" "$BASE" || { echo "join_equal: no base"; exit 1; }
cp tools/qa/join_equal.gd "$B/tools/qa/"
bash "$B/tools/godot_import.sh" "$G" "$B" "$O/import_base.log" || exit 1
bad=0; n=0
for w in ${WORLDS:-new d15 last}; do
	zstd -q -d -f "tools/qa/join_worlds/save_$w.json.zst" -o "$O/save_$w.json" || { bad=$((bad + 1)); continue; }
	for side in base new; do
		d=.; [ $side = base ] && d=$B
		"$G" --headless --path "$d" -s res://tools/qa/join_equal.gd -- mode=equal save="$O/save_$w.json" label="$w" steps="${STEPS:-1800}" >"$O/$side.$w.log" 2>&1
		grep -aE "SCRIPT ERROR|Parse Error" "$O/$side.$w.log" | head -5
		grep -a "^JE " "$O/$side.$w.log" >"$O/$side.$w.txt"
	done
	n=$((n + 1))
	cat "$O/new.$w.txt"
	if [ "$(wc -l <"$O/new.$w.txt")" = 6 ] && cmp -s "$O/base.$w.txt" "$O/new.$w.txt"; then echo "$w: same as the base"; else bad=$((bad + 1)); echo "$w: DIFFERS"; diff "$O/base.$w.txt" "$O/new.$w.txt" | head; fi
	"$G" --headless --path . -s res://tools/qa/join_equal.gd -- mode=spread save="$O/save_$w.json" label="$w" 2>&1 | grep -aE "^JH |SCRIPT ERROR"
done
echo "join_equal: $n worlds, $bad different"
