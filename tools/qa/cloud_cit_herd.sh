#!/usr/bin/env bash
# Lane cit-herd (2026-12-10): base vs lane A/B of family business herding. tools/cit_herd_measure.gd (the cit-progress
# stage 3 brain on a citizens-ON world, read-only CITHERD lines: plans started and max concurrent per kind, built,
# hunger, idle, shortage days, first tech, END hash) runs on THIS tree ("lane") and on BASE, checked out from a full
# clone of the public repo with the measure copied in unchanged, for each seed in SEEDS to MIN game minutes, every
# process in parallel. Then prints the CITHERD lines base vs lane per seed and "script errors: N" per process.
#   BASE      base commit (default 75c19c66, rc2 before the lane)        SEEDS  default "1 7 11"     MIN  default 360
#   NO_LANE_IMPORT=1  this tree is already imported (tools/qa/cloud_cit_food_probe.sh runs Godot in it meanwhile)
#   LANE_SHA  optional: run the lane side at this commit too (checked out like BASE) instead of this tree; with
#             LANE_SHA=BASE both sides must print the same END hashes (a determinism check of the tool itself)
# cloudtest --committed --timeout 60 --artifacts "citherd_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- bash tools/qa/cloud_cit_herd.sh
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=${BASE:-75c19c66}
SEEDS=${SEEDS:-1 7 11}
MIN=${MIN:-360}
LANE_SHA=${LANE_SHA:-}
OUT=$PWD/citherd_out
mkdir -p "$OUT"
TOOL=$PWD/tools/cit_herd_measure.gd
echo "lane tree: $(git log --oneline -1 | cut -c1-120)"
nproc
rm -rf ../herd_full
git clone -q https://github.com/Owen-Silva/project-colony.git ../herd_full
# checkout <side> <sha>: a detached worktree of the full clone with the measure copied in, imported.
checkout() {
	local d
	d=$(cd .. && pwd)/herd_$1
	rm -rf "$d"
	git -C ../herd_full worktree add -q --detach "$d" "$2" || { echo "CITHERD no commit $2" >&2; return 1; }
	mkdir -p "$d/tools" && cp "$TOOL" "$d/tools/cit_herd_measure.gd"
	bash tools/godot_import.sh "$G" "$d" "$OUT/import_$1.log" >&2 || return 1
	echo "$d"
}
declare -A DIR
DIR[base]=$(checkout base "$BASE") || exit 1
if [ -n "$LANE_SHA" ]; then
	DIR[lane]=$(checkout lane "$LANE_SHA") || exit 1
else
	DIR[lane]=$PWD
	[ "${NO_LANE_IMPORT:-0}" = "1" ] || bash tools/godot_import.sh "$G" . "$OUT/import_lane.log" || exit 1
fi
echo "base: $(git -C "${DIR[base]}" log --oneline -1 | cut -c1-120)"
echo "lane: $(git -C "${DIR[lane]}" log --oneline -1 | cut -c1-120)$([ -z "$LANE_SHA" ] && [ -n "$(git status --porcelain -- sim)" ] && echo ' +dirty sim')"
for side in base lane; do
	for sd in $SEEDS; do
		(cd "${DIR[$side]}" && $G --headless --path . -s tools/cit_herd_measure.gd -- --seed=$sd --min=$MIN) \
			>"$OUT/${side}_s$sd.log" 2>&1 &
	done
done
wait
for sd in $SEEDS; do
	echo "== seed $sd"
	for side in base lane; do
		L="$OUT/${side}_s$sd.log"
		grep -E "^CITHERD" "$L" | cut -c1-1200 | sed "s/^/$side /"
	done
	for side in base lane; do
		L="$OUT/${side}_s$sd.log"
		echo "$side seed $sd script errors: $(grep -c "SCRIPT ERROR" "$L")"
		grep -A3 "SCRIPT ERROR" "$L" | head -12
	done
	b=$(grep "^CITHERD END" "$OUT/base_s$sd.log" | sed 's/.*hash=//')
	l=$(grep "^CITHERD END" "$OUT/lane_s$sd.log" | sed 's/.*hash=//')
	echo "seed $sd hashes: base=${b:-none} lane=${l:-none} $([ -n "$b" ] && [ "$b" = "$l" ] && echo SAME || echo DIFFER)"
done
