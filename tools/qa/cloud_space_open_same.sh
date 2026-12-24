#!/usr/bin/env bash
# Lane space-open: a town where nobody researches the late cards is the same town as before the lane. tools/firm_probe.gd
# (a signed citizens town, every research up to the charter's page) runs unchanged on BASE and on this tree; every line it
# prints, the state hashes at the start and the end among them, must be the same. Judge by "SAME GATE OK|BAD".
# cloudtest --committed --fetch-depth 0 --timeout 170 --artifacts "same_out/*.log" --setup "$SH" -- "bash tools/qa/cloud_space_open_same.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=${BASE:-37e3977ab}
SEEDS=${SEEDS:-1 2}
DAYS=${DAYS:-24}
OUT=$PWD/same_out
mkdir -p "$OUT"
rm -rf /tmp/samebase
git worktree add -q /tmp/samebase "$BASE" || { echo "SAME GATE BAD no base"; exit 1; }
bash tools/godot_import.sh "$G" . "$OUT/import_new.log" || { echo "SAME GATE BAD import"; exit 1; }
bash tools/godot_import.sh "$G" /tmp/samebase "$OUT/import_old.log" || { echo "SAME GATE BAD import base"; exit 1; }
cmp tools/firm_probe.gd /tmp/samebase/tools/firm_probe.gd || { echo "SAME GATE BAD the probe itself changed"; exit 1; }
one() { # <side> <seed>
	local d=.
	[ "$1" = old ] && d=/tmp/samebase
	timeout 9000 "$G" --headless --path "$d" -s tools/firm_probe.gd -- --seed="$2" --days="$DAYS" 2>&1 |
		awk '{print; fflush()} /Parse Error/ {exit}' | head -c 20000000 >"$OUT/${1}_$2.log"
}
export -f one
export G OUT DAYS
for s in $SEEDS; do for side in old new; do echo "$side $s"; done; done | xargs -P "$(nproc)" -L 1 bash -c 'one "$@"' _
bad=0
for s in $SEEDS; do
	for side in old new; do
		grep -aqE "^PROBE END .*hash=" "$OUT/${side}_$s.log" || { echo "seed $s $side did not finish"; bad=1; }
		grep -am 5 -E "SCRIPT ERROR|Parse Error" "$OUT/${side}_$s.log" && bad=1
		grep -aE "^(PROBE|TOWN|FIRM|SCAN|UP|BANK) " "$OUT/${side}_$s.log" >"$OUT/${side}_$s.lines"
		grep -aE "^PROBE (start|END)" "$OUT/${side}_$s.lines" | sed "s/^/$side /"
	done
	if cmp -s "$OUT/old_$s.lines" "$OUT/new_$s.lines"; then echo "seed $s: $(wc -l <"$OUT/new_$s.lines") lines, all the same"
	else echo "seed $s DIFFERS"; diff "$OUT/old_$s.lines" "$OUT/new_$s.lines" | head -10 | cut -c1-300; bad=1; fi
done
echo "SAME GATE $([ $bad = 0 ] && echo OK || echo BAD)"
[ $bad = 0 ]
