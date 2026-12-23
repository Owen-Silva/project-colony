#!/bin/bash
# Lane old-world: v0.2.11 worlds played on for six days in v0.2.11 and in this branch, side by side (tools/old_world.gd).
#   cloudtest --committed --fetch-depth 0 --setup <Godot 4.7.2, as gates.sh> -- bash tools/cloud_old_world.sh "a b" [days]
# OLD_WORLD_BASE = the old version's commit. Prints OW lines and one table per world; artifacts in ow_out/.
set -u
BASE=${OLD_WORLD_BASE:-cbb1e4b8ca645038f2d727ecb94af3f47c4ef2b5}
WORLDS=${1:-a b c d}; DAYS=${2:-6}
G=$PWD/Godot_v4.7.2-stable_linux.x86_64; NEW=$PWD; OLD=/tmp/base; OUT=$PWD/ow_out
mkdir -p "$OUT"
git worktree add -q $OLD "$BASE" && cp tools/old_world.gd $OLD/tools/ || { echo "OW BAD no old checkout"; exit 1; }
(cd $OLD && timeout 400 "$G" --headless --path . --import >/dev/null 2>&1); timeout 400 "$G" --headless --path . --import >/dev/null 2>&1
go() { (cd "$1" && timeout 7000 "$G" --headless --path . -s tools/old_world.gd -- "${@:3}" >"$OUT/$2.log" 2>&1); }
one() {
	go $OLD "make_$1" --mode=make --world=$1 --out="$OUT"
	[ -f "$OUT/$1.json" ] || return
	go $OLD "run_$1_old" --mode=run --world=$1 --tag=old --in="$OUT" --days=$DAYS &
	go "$NEW" "run_$1_new" --mode=run --world=$1 --tag=new --in="$OUT" --days=$DAYS --reload=1 &
	wait
	go $OLD "ctl_$1_old" --mode=controls --world=$1 --tag=old --in="$OUT"
	go "$NEW" "ctl_$1_new" --mode=controls --world=$1 --tag=new --in="$OUT"
}
for w in $WORLDS; do one $w & done; wait
for w in $WORLDS; do
	echo "===== world $w"
	for k in make_$w run_${w}_old run_${w}_new ctl_${w}_old ctl_${w}_new; do
		echo "OW ERRORS $k script=$(grep -c 'SCRIPT ERROR' "$OUT/$k.log" 2>/dev/null) error=$(grep -c '^ERROR' "$OUT/$k.log" 2>/dev/null)"
		grep -A2 'SCRIPT ERROR' "$OUT/$k.log" | sort | uniq -c | sort -rn | head -6
	done
	grep -hE "^OW" "$OUT/make_$w.log"
	grep -hE "^OW (RUN|RELOAD|LOAD|ev load)" "$OUT"/run_${w}_*.log
	grep -hE "^OW (PRESS|LOAD|laws|CONTROLS)" "$OUT"/ctl_${w}_*.log
	python3 tools/old_world_table.py "$OUT" $w
done
rm -f "$OUT"/?.json
echo "OW ALL DONE $WORLDS"
