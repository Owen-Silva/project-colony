#!/usr/bin/env bash
# Lane cit-idle (2026-12-10): who is "idle" and why. tools/cit_idle_measure.gd (the stage 3 brain on a citizens-ON world,
# read-only CITIDLE lines: per-adult buckets, the v0.1.9 HUD idle number, adults standing still and why, open public
# places, hunger, techs, END hash) runs on each side in SIDES ("name=sha", or "name=." for THIS tree), for each seed in
# SEEDS and each crew mode in CREWS (player = the brain manages the works crew; default = it never touches it), to MIN
# game minutes, every process in parallel. Prints the CITIDLE lines per seed/mode and "script errors: N" per process.
#   SIDES default "v019=3a6e250b herd=bfab8135 lane=."   SEEDS default "1 7 11"   CREWS default "player default"
# cloudtest --committed --timeout 60 --artifacts "citidle_out/**" --setup "$SH" -- bash tools/qa/cloud_cit_idle.sh
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
SIDES=${SIDES:-v019=3a6e250b herd=bfab8135 lane=.}
SEEDS=${SEEDS:-1 7 11}
CREWS=${CREWS:-player default}
MIN=${MIN:-360}
MODES=${MODES:-31}       # lane tree only: --mode (citizens.idle_mode bits; 31 = the fix as shipped)
OUT=$PWD/citidle_out
mkdir -p "$OUT"
TOOL=$PWD/tools/cit_idle_measure.gd
echo "this tree: $(git log --oneline -1 | cut -c1-120)"
nproc
rm -rf ../idle_full
git clone -q https://github.com/Owen-Silva/project-colony.git ../idle_full
declare -A DIR
NAMES=()
for sv in $SIDES; do
	n=${sv%%=*}
	sha=${sv#*=}
	NAMES+=("$n")
	if [ "$sha" = "." ]; then
		DIR[$n]=$PWD
		$G --headless --path . --import >"$OUT/import_$n.log" 2>&1
	else
		d=$(cd .. && pwd)/idle_$n
		rm -rf "$d"
		git -C ../idle_full worktree add -q --detach "$d" "$sha" || { echo "CITIDLE no commit $sha" >&2; exit 1; }
		mkdir -p "$d/tools" && cp "$TOOL" "$d/tools/cit_idle_measure.gd"
		# v0.1.9's stage 3 brain has no works crew manager: drop the override there (player == default on that side)
		grep -q "func _cit_crew" "$d/tests/test_stage3_pacing.gd" || sed -i '/^\tfunc _cit_crew/,/^\t\t\tsuper._cit_crew()/d' "$d/tools/cit_idle_measure.gd"
		(cd "$d" && $G --headless --path . --import >"$OUT/import_$n.log" 2>&1)
		DIR[$n]=$d
	fi
	echo "$n: $(git -C "${DIR[$n]}" log --oneline -1 | cut -c1-120)"
done
for n in "${NAMES[@]}"; do
	for sd in $SEEDS; do
		for cm in $CREWS; do
			for md in $MODES; do
				[ "$md" != 15 ] && [ "${DIR[$n]}" != "$PWD" ] && continue
				sfx=""; [ "$md" != 15 ] && sfx="_m$md"
				(cd "${DIR[$n]}" && $G --headless --path . -s tools/cit_idle_measure.gd -- --seed=$sd --min=$MIN --crew=$cm --mode=$md) \
					>"$OUT/${n}_s${sd}_$cm$sfx.log" 2>&1 &
			done
		done
	done
done
wait
for sd in $SEEDS; do
	for cm0 in $CREWS; do
	for md in $MODES; do
		cm=$cm0; [ "$md" != 15 ] && cm="${cm0}_m$md"
		echo "== seed $sd crew $cm"
		for n in "${NAMES[@]}"; do
			[ -f "$OUT/${n}_s${sd}_$cm.log" ] || continue
			grep -E "^CITIDLE" "$OUT/${n}_s${sd}_$cm.log" | cut -c1-1500 | sed "s/^/$n /"
		done
		for n in "${NAMES[@]}"; do
			L="$OUT/${n}_s${sd}_$cm.log"
			[ -f "$L" ] || continue
			echo "$n seed $sd crew $cm script errors: $(grep -c "SCRIPT ERROR" "$L")"
			grep -A3 "SCRIPT ERROR" "$L" | head -8
		done
	done
done
done
