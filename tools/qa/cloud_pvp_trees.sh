#!/usr/bin/env bash
# Cloud only (Linux, --fetch-depth 0): which commit moves the recorded war (tools/cloud_army_pvp_xplat.sh), and what in it.
#   bash tools/qa/cloud_pvp_trees.sh <commit whose sim/ part is taken out> <base> <commit> <commit> ...
# Plays both recordings on every tree named, and on <base> and the last one without the sim/ part of the first. One line
# per tree and role: "TREE <name> <role> checked=N diff=N first_diff=T end=<hash>". Then PEOPLE: the values that differ.
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only"; exit 1; }
OUT_=$1; BASE=$2; shift
LAST=${!#}
export G=$PWD/Godot_v4.7.2-stable_linux.x86_64 W=$PWD/../pvp_trees H=$PWD
mkdir -p "$W" pvp_out
make() {   # <name> <commit>
	mkdir -p "$W/$1" && git archive "$2" | tar -x -C "$W/$1"
	cp tools/qa/pvp_people.gd "$W/$1/tools/qa/"
}
names=""
for c in "$@"; do make "$c" "$c"; names="$names $c"; done
for c in "$BASE" "$LAST"; do
	make "$c-without" "$c"
	git show "$OUT_" -- sim | (cd "$W/$c-without" && patch -R -p1 --no-backup-if-mismatch) || { echo "TREES BAD: can not take $OUT_ out of $c"; exit 1; }
	names="$names $c-without"
done
play() {
	local n=$1 r fx L
	bash tools/godot_import.sh "$G" "$W/$n" "pvp_out/import_$n.log" | tail -1
	for r in on off; do
		fx=res://tools/fixtures/lockstep_xplat_army_pvp$([ $r = off ] && echo _off).json
		L=pvp_out/${n}_$r.log
		XDG_DATA_HOME="$W/home_$n" timeout 900 "$G" --headless --path "$W/$n" -s tools/army_pvp_replay.gd -- --fixture=$fx >"$L" 2>&1
		echo "TREE $n $r $(grep -a '^PVP recorder_match' "$L" | cut -d' ' -f3-) end=$(grep -a '^PVP end' "$L" | grep -oE 'hash=[0-9]+' | cut -d= -f2) parts=$(grep -a ' DIFF ' "$L" | grep -oE 'parts=.*' | sort -u | tr '\n' ' ') errors=$(grep -acE 'SCRIPT ERROR|Parse Error' "$L")"
	done
}
people() {
	mkdir -p "$W/people_$1"
	XDG_DATA_HOME="$W/home_$1" timeout 1500 "$G" --headless --path "$W/$1" -s tools/qa/pvp_people.gd -- --fixture=res://tools/fixtures/lockstep_xplat_army_pvp.json --from=48601 --to=49500 --out="$W/people_$1" 2>&1 | grep -aE "^PEOPLE|SCRIPT ERROR|Parse Error"
}
export -f play people
printf '%s\n' $names | xargs -P4 -I{} bash -c 'play {}' | grep -v "IMPORT OK" | sort
printf '%s\n' "$BASE" "$LAST" "$BASE-without" "$LAST-without" | xargs -P4 -I{} bash -c 'people {}'
D=tools/qa/pvp_people_diff.py
python3 $D "$BASE without $OUT_ -> $BASE" "$W/people_$BASE-without" "$W/people_$BASE" | tee pvp_out/people.txt
python3 $D "$BASE -> $LAST" "$W/people_$BASE" "$W/people_$LAST"
echo "TREES DONE"
