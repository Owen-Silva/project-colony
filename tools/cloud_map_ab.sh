#!/usr/bin/env bash
# Lane draw-speed: the open map's frame time, base against this checkout, on ONE runner (software GL: relative numbers
# only). Two side trees, each imported once, then rounds of every config on both trees, back to back, the order turned
# round each round so a runner that drifts hits all alike. Same bench flags as tools/cloud_sun_bench.sh "map".
#   bash tools/cloud_map_ab.sh <base-ref>      env: MA_REPS (4)  MA_SECONDS (45)  MA_RES (1280x720)
#      MA_CFG ("off sun wx both rain duskrain")   rain = both with a storm in view, duskrain = the same at dusk
# Lines: MAPAB RUN <base|head> <cfg> <the BENCH scen line>
#        MAPAB COST <side> <cfg> p50=<ms> (+x.x% of its off) median=<ms> mean=<ms> tick=<ms> runs=N spread=<min>..<max>
#        MAPAB HEAD/BASE <cfg> p50 +x.x%     MAPAB DONE | INVALID <why>
# cloudtest --committed --display --fetch-depth 0 --timeout 120 --setup "<SGL>" -- "bash tools/cloud_map_ab.sh <base>"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
BASE=${1:?usage: cloud_map_ab.sh <base-ref>}
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
SECS=${MA_SECONDS:-45}
CFGS=${MA_CFG:-off sun wx both rain duskrain}
O=$PWD/map_ab_out
B=$PWD/../map_ab_base
H=$PWD/../map_ab_head
mkdir -p "$O"
: >"$O/results.txt"
git worktree add -q --detach "$B" "$BASE" && git worktree add -q --detach "$H" HEAD || { echo "MAPAB INVALID no side tree"; exit 1; }
for D in "$B" "$H"; do bash tools/godot_import.sh "$G" "$D" || { echo "MAPAB INVALID import failed"; exit 1; }; done
flags() {
	case $1 in
		off) echo "--bench-local=day --bench-sky=clear" ;;
		sun) echo "--bench-local=day --bench-sky=clear --bench-sun" ;;
		wx) echo "--bench-local=day --bench-sky=clear --bench-wx" ;;
		both) echo "--bench-local=day --bench-sky=clear --bench-sun --bench-wx" ;;
		rain) echo "--bench-local=day --bench-sky=rain --bench-sun --bench-wx" ;;
		duskrain) echo "--bench-local=dusk --bench-sky=rain --bench-sun --bench-wx" ;;
	esac
}
miss=0
one() {   # side cfg round
	local D=$B U L line
	[ "$1" = head ] && D=$H
	U=$(mktemp -d)
	L=$O/$1_$2_$3.log
	# shellcheck disable=SC2046
	(cd "$D" && XDG_DATA_HOME=$U timeout $((SECS * 4 + 240)) "$G" --path . --seed=77 --worldgen=2 --bench="$SECS" --bench-mapopen $(flags "$2") \
		--resolution "${MA_RES:-1280x720}" --rendering-driver opengl3) >"$L" 2>&1
	rm -rf "$U"
	line=$(grep -a -m1 "^BENCH scen:" "$L")
	if [ -z "$line" ]; then
		echo "MAPAB RUN $1 $2 no result: $(grep -a -m1 -E 'SCRIPT ERROR|ERROR|crash' "$L" | cut -c1-200)"
		miss=1
		return
	fi
	echo "MAPAB RUN $1 $2 ${line#BENCH scen: }"
	echo "$1 $2 $line" >>"$O/results.txt"
}
for r in $(seq 1 "${MA_REPS:-4}"); do
	C=$CFGS
	S="base head"
	[ $((r % 2)) = 0 ] && C=$(echo "$CFGS" | tr ' ' '\n' | tac | tr '\n' ' ') && S="head base"
	for c in $C; do for s in $S; do one "$s" "$c" "$r"; done; done
done
python3 - "$O/results.txt" "$CFGS" <<'PY'
import re, statistics as st, sys
d = {}
for ln in open(sys.argv[1]):
    s, c = ln.split()[:2]
    v = dict(re.findall(r"(\w+)=([\d.]+)", ln))
    d.setdefault((s, c), []).append((float(v["p50_ms"]), float(v["mean_ms"]), float(v["tick_ms"])))
avg = lambda k, i: st.mean(x[i] for x in d[k])
for s in ("base", "head"):
    for c in sys.argv[2].split():
        k, o = (s, c), (s, "off")
        if k not in d:
            continue
        p = [x[0] for x in d[k]]
        rel = f"{(st.mean(p) / avg(o, 0) - 1) * 100:+.1f}%" if o in d else "?"
        rm = f"{(avg(k, 1) / avg(o, 1) - 1) * 100:+.1f}%" if o in d else "?"
        print(f"MAPAB COST {s} {c} p50={st.mean(p):.2f} ({rel}) median={st.median(p):.2f} mean={avg(k, 1):.2f} ({rm}) tick={avg(k, 2):.4f} runs={len(p)} spread={min(p):.2f}..{max(p):.2f}")
for c in sys.argv[2].split():
    if ("base", c) in d and ("head", c) in d:
        print(f"MAPAB HEAD/BASE {c} p50 {(avg(('head', c), 0) / avg(('base', c), 0) - 1) * 100:+.1f}%")
PY
E=$(cat "$O"/*.log | grep -ac "SCRIPT ERROR\|SHADER ERROR")
grep -ah -m3 -A2 "SCRIPT ERROR\|SHADER ERROR" "$O"/*.log | head -12
[ "$miss" = 0 ] && [ "$E" = 0 ] && echo "MAPAB DONE errors=0" || echo "MAPAB INVALID missing=$miss errors=$E"
