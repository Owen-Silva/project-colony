#!/usr/bin/env bash
# Lane sun-l7: what the real sun and the live weather cost, on ONE runner and ONE tree (software GL: relative numbers
# only). Every scenario runs the scripted bench colony (game/bench.gd) four ways: off, sun, wx (weather), both; the
# order is off sun wx both both wx sun off, SB_REPS times, so a runner that drifts hits all four alike.
# env: SB_SCEN     day midnight dusk rain fogsnow map town townnight walk (default: the first six)
#      SB_SECONDS  (45: long enough to average over the machine's once-a-minute stall)   SB_REPS (1)
#      SB_CFG      "off sun wx both"
#      SB_GEN      2 = the biome worlds players get (default), 1 = the frozen gen 1 the other benches boot
# Lines: SUNBENCH RUN <scenario> <cfg> <the BENCH scen line>
#        SUNBENCH COST <scenario> <cfg> p50=<ms> (+x.x%) mean=<ms> (+x.x%) tick=<ms> (+x.x%) runs=N spread_p50=<min>..<max>
#        SUNBENCH GATE OK | BAD <scenario:cfg ...>   (p50 or tick over +3% of off)   SUNBENCH INVALID <why>
# cloudtest --committed --display --timeout 90 --setup "<SGL>" -- "bash tools/cloud_sun_bench.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
SCEN=${SB_SCEN:-day midnight dusk rain fogsnow map}
SECS=${SB_SECONDS:-45}
CFGS=${SB_CFG:-off sun wx both}
BACK=$(echo "$CFGS" | tr ' ' '\n' | tac | tr '\n' ' ')
O=sun_bench_out
mkdir -p $O
: >$O/results.txt
bash tools/godot_import.sh "$G" . || { echo "SUNBENCH INVALID import failed"; exit 1; }
flags() {
	case $1 in
		day) echo "--bench-local=day --bench-sky=clear --bench-stay" ;;
		dusk) echo "--bench-local=dusk --bench-sky=clear --bench-stay" ;;
		midnight) echo "--bench-local=midnight --bench-sky=clear --bench-stay" ;;
		rain | snow | fog | fogsnow) echo "--bench-local=day --bench-sky=$1 --bench-stay" ;;
		map) echo "--bench-local=day --bench-sky=clear --bench-mapopen" ;;
		town) echo "--bench-downtown=60 --bench-local=day --bench-sky=clear" ;;
		townnight) echo "--bench-downtown=60 --bench-local=midnight --bench-sky=clear" ;;
		walk) echo "--bench-local=dusk" ;;        # the old route, with its storm and its map phase
		*) echo "--unknown-scenario-$1" ;;
	esac
}
cfg() {
	case $1 in sun) echo "--bench-sun" ;; wx) echo "--bench-wx" ;; both) echo "--bench-sun --bench-wx" ;; esac
}
miss=0
for S in $SCEN; do
	for r in $(seq 1 "${SB_REPS:-1}"); do
		n=0
		for C in $CFGS $BACK; do
			n=$((n + 1))
			U=$(mktemp -d)
			L=$O/${S}_${C}_${r}_$n.log
			# shellcheck disable=SC2046
			XDG_DATA_HOME=$U timeout $((SECS * 4 + 240)) "$G" --path . --seed=77 --worldgen="${SB_GEN:-2}" --bench="$SECS" $(flags "$S") $(cfg "$C") \
				--resolution "${SB_RES:-1280x720}" --rendering-driver opengl3 >"$L" 2>&1
			rm -rf "$U"
			line=$(grep -a -m1 "^BENCH scen:" "$L")
			if [ -z "$line" ]; then
				echo "SUNBENCH RUN $S $C no result: $(grep -a -m1 -E 'SCRIPT ERROR|ERROR|crash' "$L" | cut -c1-200)"
				miss=1
				continue
			fi
			echo "SUNBENCH RUN $S $C ${line#BENCH scen: }"
			echo "$S $C $line" >>$O/results.txt
			grep -a "^BENCH prof" "$L" | sed "s/^/SUNBENCH PROF $S $C /" >>$O/prof.txt
		done
	done
done
awk '{
	k = $1 SUBSEP $2
	if (!($1 in seen)) { seen[$1] = 1; order[++ns] = $1 }
	for (j = 3; j <= NF; j++) if (split($j, kv, "=") == 2) v[kv[1]] = kv[2] + 0
	N[k]++; P[k] += v["p50_ms"]; M[k] += v["mean_ms"]; T[k] += v["tick_ms"]
	if (!(k in lo) || v["p50_ms"] < lo[k]) lo[k] = v["p50_ms"]
	if (v["p50_ms"] > hi[k]) hi[k] = v["p50_ms"]
}
function pct(a, b) { return b > 0 ? sprintf("%+.1f%%", (a / b - 1) * 100) : "?" }
END {
	nc = split("off sun wx both", c, " ")
	for (i = 1; i <= ns; i++) {
		o = order[i] SUBSEP "off"
		for (j = 1; j <= nc; j++) {
			k = order[i] SUBSEP c[j]
			if (!N[k]) continue
			p = P[k] / N[k]; m = M[k] / N[k]; t = T[k] / N[k]
			if (N[o]) { bp = P[o] / N[o]; bm = M[o] / N[o]; bt = T[o] / N[o] }
			printf "SUNBENCH COST %s %s p50=%.2f (%s) mean=%.2f (%s) tick=%.4f (%s) runs=%d spread_p50=%.2f..%.2f\n", order[i], c[j], p, pct(p, bp), m, pct(m, bm), t, pct(t, bt), N[k], lo[k], hi[k]
			if (c[j] != "off" && (p > bp * 1.03 || t > bt * 1.03)) bad = bad " " order[i] ":" c[j]
		}
	}
	print (bad == "" ? "SUNBENCH GATE OK" : "SUNBENCH GATE BAD" bad)
}' $O/results.txt
cat $O/prof.txt 2>/dev/null | cut -c1-900
E=$(cat $O/*.log | grep -ac "SCRIPT ERROR")
grep -ah -m3 -A2 "SCRIPT ERROR" $O/*.log | head -12
[ "$miss" = 0 ] && [ "$E" = 0 ] && echo "SUNBENCH DONE script_errors=0" || echo "SUNBENCH INVALID missing=$miss script_errors=$E"
