#!/usr/bin/env bash
# Lane firm-grow: tools/firm_probe.gd (why companies do or do not grow) on the towns of tools/cloud_subsidy_ab.sh.
# BASE=<sha> also runs that commit with THIS tree's probe ("old"); without it only this tree ("new"). BPS "0:36" = no
# subsidy for 36 days, "0:36:500" = the same with a 5 % land tax (its logs are named <side>_0land500_<seed>.log). Every log is an artifact; tables: python3 tools/firm_probe_table.py probe_out/*.log
# cloudtest --committed --fetch-depth 0 --timeout 340 --artifacts "probe_out/*.log" --setup "$SH" -- "BPS=0:36 bash tools/cloud_firm_probe.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=${BASE:-}
BPS=${BPS:-0:36}
SEEDS=${SEEDS:-1 2 3 4}
FAMILIES=${FAMILIES:-60}
OUT=$PWD/probe_out
SIDES=new
mkdir -p "$OUT"
bash tools/godot_import.sh "$G" . "$OUT/import_new.txt" || exit 1
if [ -n "$BASE" ]; then
	SIDES="old new"
	rm -rf /tmp/probebase
	git worktree add -q /tmp/probebase "$BASE" || exit 1
	cp tools/firm_probe.gd /tmp/probebase/tools/firm_probe.gd
	bash tools/godot_import.sh "$G" /tmp/probebase "$OUT/import_old.txt" || exit 1
fi
one() { # <side> <bp:days> <seed>
	local d=. bp days land
	IFS=: read -r bp days land <<<"$2"
	local tag=$bp${land:+land$land}
	[ "$1" = old ] && d=/tmp/probebase
	"$G" --headless --path "$d" -s tools/firm_probe.gd -- --seed="$3" --bp="$bp" --days="$days" --land="${land:--1}" --families="$FAMILIES" >"$OUT/${1}_${tag}_$3.log" 2>&1
	grep -aE "^(TOWN|SCAN|BANK|PROBE) " "$OUT/${1}_${tag}_$3.log" | cut -c1-420 | sed "s/^/$1 /"
}
export -f one
export G OUT FAMILIES
for b in $BPS; do for s in $SEEDS; do for side in $SIDES; do echo "$side $b $s"; done; done; done |
	xargs -P "$(nproc)" -L 1 bash -c 'one "$@"' _
ERRS=$(cat "$OUT"/*_*_*.log | grep -ac "SCRIPT ERROR")
want=$(( $(echo $BPS | wc -w) * $(echo $SEEDS | wc -w) * $(echo $SIDES | wc -w) ))
got=$(cat "$OUT"/*_*_*.log | grep -acE "^PROBE END .*hash=")
echo "PROBE DONE runs=$got of $want script_errors=$ERRS"
[ "$got" = "$want" ] && [ "$ERRS" = 0 ]
