#!/bin/bash
# Lane old-world: v0.2.11 worlds played on for six days in v0.2.11 and in this branch, side by side (tools/old_world.gd).
#   cloudtest --committed --fetch-depth 0 --setup <Godot 4.7.2, as gates.sh> -- bash tools/cloud_old_world.sh "a b" [days]
# OLD_WORLD_BASE = the old version's commit; OLD_WORLD_NEW = another commit to play as "new" instead of this checkout. Prints OW lines and one table per world; artifacts in ow_out/.
set -u
BASE=${OLD_WORLD_BASE:-cbb1e4b8ca645038f2d727ecb94af3f47c4ef2b5}
BASE10=bb4aef30f     # v0.2.10: worlds named ?x are made and played there instead of in BASE
WORLDS=${1:-a b c d}; DAYS=${2:-6}
G=$PWD/Godot_v4.7.2-stable_linux.x86_64; NEW=$PWD; OLD=/tmp/base; OUT=$PWD/ow_out
mkdir -p "$OUT"
git worktree add -q $OLD "$BASE" && cp tools/old_world.gd $OLD/tools/ || { echo "OW BAD no old checkout"; exit 1; }
OLDER=/tmp/base10; FIX=/tmp/fix
git worktree add -q $OLDER $BASE10 && cp tools/old_world.gd $OLDER/tools/ || { echo "OW BAD no v0.2.10 checkout"; exit 1; }
if [ -n "${OLD_WORLD_NEW:-}" ]; then
	NEW=/tmp/new; git worktree add -q $NEW "$OLD_WORLD_NEW" && cp tools/old_world.gd $NEW/tools/ && cp tests/test_old_world_key.gd $NEW/tests/ || { echo "OW BAD no new checkout"; exit 1; }
fi
# A trial copy, never committed: an over-full firm sheds a tenth a day instead of all at once (run_c_fix1).
git worktree add -q $FIX HEAD && python3 - $FIX/sim/econ/firms.gd <<'PY' || { echo "OW BAD no trial checkout"; exit 1; }
import sys
t = open(sys.argv[1], newline="").read()
a = "\ttgt = clampi(tgt, 0, jmax)\n"
assert t.count(a) == 1
open(sys.argv[1], "w", newline="").write(t.replace(a, "\ttgt = clampi(tgt, 0, jmax if oj >= 0 else maxi(jmax, w_now - taper(w_now)))\n"))
PY
for x in $OLDER $FIX; do (cd $x && timeout 400 "$G" --headless --path . --import >/dev/null 2>&1); done
(cd $OLD && timeout 400 "$G" --headless --path . --import >/dev/null 2>&1); (cd "$NEW" && timeout 400 "$G" --headless --path . --import >/dev/null 2>&1)
go() { (cd "$1" && timeout 7000 "$G" --headless --path . -s tools/old_world.gd -- "${@:3}" >"$OUT/$2.log" 2>&1); }
one() {
	local OLD=$OLD seed=7 play=0 jobs=0; case $1 in ?x) OLD=$OLDER;; ?2) seed=22 play=8;; ?3) jobs=1;; esac     # b2 = world b on seed 22, played on longer first; b3 = b with /jobs on
	go $OLD "make_$1" --mode=make --world=$1 --seed=$seed --play=$play --jobs=$jobs --out="$OUT"
	[ -f "$OUT/$1.json" ] || return
	go $OLD "run_$1_old" --mode=run --world=$1 --tag=old --in="$OUT" --days=$DAYS &
	go "$NEW" "run_$1_new" --mode=run --world=$1 --tag=new --in="$OUT" --days=$DAYS --reload=1 &
	wait
	if [ $1 = c ]; then      # two trial repairs of the layoffs
		go $FIX run_c_fix1 --mode=run --world=c --tag=fix1 --in="$OUT" --days=$DAYS &
		go "$NEW" run_c_fix2 --mode=run --world=c --tag=fix2 --in="$OUT" --days=$DAYS --relevel=1 &
		wait
	fi
	go $OLD "ctl_$1_old" --mode=controls --world=$1 --tag=old --in="$OUT"
	go "$NEW" "ctl_$1_new" --mode=controls --world=$1 --tag=new --in="$OUT"
}
lane() { for w in "$@"; do case " $WORLDS " in *" $w "*) one $w;; esac; done; }
lane a d e b2 bx b3 cx & lane b c c2 a2 & wait     # four processes at most, an old and a new one side by side, so tick times compare
if [ -f "$OUT/d.json" ]; then
	for k in test_old_world_key test_hot_unlock_save; do
		(cd "$NEW" && OLD_WORLD_D="$OUT/d.json" COLONY_TEST_ONLY=$k timeout 600 "$G" --headless --path . -s tests/run_tests.gd >"$OUT/$k.log" 2>&1)
		echo "OW TEST $k: script errors $(grep -c 'SCRIPT ERROR' "$OUT/$k.log")"; grep -E "^OW KEY|FAIL|passed" "$OUT/$k.log" | tail -12
	done
fi
for w in $WORLDS; do
	echo "===== world $w"
	for k in $([ $w = c ] && echo run_c_fix1 run_c_fix2) make_$w run_${w}_old run_${w}_new ctl_${w}_old ctl_${w}_new; do
		echo "OW ERRORS $k script=$(grep -c 'SCRIPT ERROR' "$OUT/$k.log" 2>/dev/null) error=$(grep -c '^ERROR' "$OUT/$k.log" 2>/dev/null)"
		grep -A2 'SCRIPT ERROR' "$OUT/$k.log" | sort | uniq -c | sort -rn | head -6
	done
	grep -hE "^OW" "$OUT/make_$w.log"
	cat "$OUT/make_$w.log" "$OUT"/run_${w}_*.log "$OUT"/ctl_${w}_*.log | grep -A1 "^ERROR" | cut -c1-200 | sort | uniq -c | sort -rn | head -6
	grep -hE "^OW (RUN|RELOAD|RELEVEL|LOAD|KEEP|POSTS|ev load)" "$OUT"/run_${w}_*.log
	grep -hE "^OW . fix[12] half" "$OUT"/run_${w}_fix*.log 2>/dev/null
	grep -hE "^OW (PRESS|CREW|LOAD|laws|CONTROLS)" "$OUT"/ctl_${w}_*.log
	python3 tools/old_world_table.py "$OUT" $w
done
for w in $WORLDS; do rm -f "$OUT/$w.json"; done
echo "OW TOTAL script errors $(cat "$OUT"/*.log | grep -c 'SCRIPT ERROR'), presses not asked $(cat "$OUT"/ctl_*.log | grep -c 'OW PRESS BAD'), controls runs finished $(cat "$OUT"/ctl_*.log | grep -c 'OW CONTROLS OK') of $(ls "$OUT"/ctl_*.log | wc -l)"
echo "OW ALL DONE $WORLDS"
