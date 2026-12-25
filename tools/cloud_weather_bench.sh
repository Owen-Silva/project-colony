#!/usr/bin/env bash
# Lane sun-l3: live-weather cost on ONE runner (relative numbers only; no pass/fail on the timings).
# 1) tools/weather_bench.gd WXB_RUNS times (default 2): scenarios off / on / rain / fogsnow / mp8off / mp8on
#    ("WXBENCH sc=..." lines), then "WXB pair" lines: the best avg_ms of each scenario against its off twin, in %.
#    Weather-on scenarios add "WXHOOK" (the weather calls alone, timed apart: what the weather costs, not what it makes
#    the colonies do); "WXB overhead" = that per tick as % of the off twin.
# 2) WXB_ARMY=1 (default): tools/army_perf_ladder.gd (rungs LADDER_ARGS, default none,400,1000,3x400 at 900 ticks)
#    four ways: weather off / on x Chill / Hard. Every configuration sets SUN_NEW_WORLDS (sim/defs.gd) and
#    WEATHER_NEW_WORLDS (sim/weather_defs.gd) both, to true or false, in this runner's copy, whatever they were; one that
#    does not come out as its name says ends the run ("WXBENCH BAD cfg=..."). Hard = the ladder's new_game line followed by a difficulty set (runner copy only).
#    "WXARMY cfg=<off|on>-<chill|hard>" then the ARMY PERF summary line of each.
# Lane sun-l7: WXB_SUN=1 adds the scenarios with the real sun (sun, both, mp8sun, mp8both) and runs the ladder
#    off / sun / both x Chill / Hard. WXB_CFGS="..." picks the configurations by name.
# WXB_GEN=2 builds the biome worlds players get (default: the frozen gen 1).
# Ends with "WXBENCH DONE script_errors=N" (N > 0 or a missing scenario = "WXBENCH BAD").
# cloudtest --committed --timeout 60 --setup "<godot linux setup>" -- "bash tools/cloud_weather_bench.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
OUT=bench_out
mkdir -p "$OUT"
$G --headless --path . --import >"$OUT/import.log" 2>&1
git log --oneline -1 2>/dev/null
LOG=$OUT/wxbench.log
: >"$LOG"
[ "${WXB_SUN:-0}" = 1 ] && export WXB_ONLY=off,sun,on,both,rain,fogsnow,mp8off,mp8sun,mp8on,mp8both
for i in $(seq 1 "${WXB_RUNS:-2}"); do
	echo "WXB run=$i" | tee -a "$LOG"
	timeout 1500 $G --headless --path . -s tools/weather_bench.gd 2>&1 | grep -aE "^WXBENCH|^WXHOOK|SCRIPT ERROR" | tee -a "$LOG"
done
awk -v sunpairs="${WXB_SUN:-0}" '/^WXBENCH sc=/{
	for (f = 2; f <= NF; f++) { split($f, kv, "="); v[kv[1]] = kv[2] }
	sc = v["sc"]; a = v["avg_ms"] + 0
	if (!(sc in best) || a < best[sc]) best[sc] = a
}
/^WXHOOK sc=/{
	for (f = 2; f <= NF; f++) { split($f, kv, "="); v[kv[1]] = kv[2] }
	sc = v["sc"]; o = v["overhead_us"] + 0
	if (!(sc in ov) || o < ov[sc]) ov[sc] = o
}
END {
	n = split("on:off rain:off fogsnow:off mp8on:mp8off" (sunpairs == "1" ? " sun:off both:off mp8sun:mp8off mp8both:mp8off" : ""), pr, " ")
	for (i = 1; i <= n; i++) {
		split(pr[i], ab, ":")
		if ((ab[1] in best) && (ab[2] in best) && best[ab[2]] > 0)
			printf "WXB pair %s vs %s: %.4f vs %.4f ms = %+.1f%%\n", ab[1], ab[2], best[ab[1]], best[ab[2]], (best[ab[1]] / best[ab[2]] - 1) * 100
		else
			printf "WXB pair %s vs %s: missing\n", ab[1], ab[2]
		if ((ab[1] in ov) && (ab[2] in best) && best[ab[2]] > 0)
			printf "WXB overhead %s: %.2f us/tick = %.1f%% of %s %.4f ms (the weather calls alone)\n", ab[1], ov[ab[1]], ov[ab[1]] / (best[ab[2]] * 1000) * 100, ab[2], best[ab[2]]
	}
}' "$LOG"
MISSING=0
SCS="off on rain fogsnow mp8off mp8on"
[ "${WXB_SUN:-0}" = 1 ] && SCS="off sun on both rain fogsnow mp8off mp8sun mp8on mp8both"
for sc in $SCS; do
	grep -q "^WXBENCH sc=$sc " "$LOG" || { echo "WXBENCH missing scenario $sc"; MISSING=1; }
done
if [ "${WXB_ARMY:-1}" = 1 ]; then
	ARGS=${LADDER_ARGS:---rungs=none,400,1000,3x400 --ticks=900}
	cp sim/weather_defs.gd /tmp/wd_orig.gd
	cp tools/army_perf_ladder.gd /tmp/ladder_orig.gd
	cp sim/defs.gd /tmp/defs_orig.gd
	CFGS="off-chill off-hard on-chill on-hard"
	[ "${WXB_SUN:-0}" = 1 ] && CFGS="off-chill sun-chill both-chill off-hard sun-hard both-hard"
	CFGS=${WXB_CFGS:-$CFGS}
	for cfg in $CFGS; do
		cp /tmp/wd_orig.gd sim/weather_defs.gd
		cp /tmp/ladder_orig.gd tools/army_perf_ladder.gd
		cp /tmp/defs_orig.gd sim/defs.gd
		case $cfg in
			off-*) SUN=false WX=false ;;
			sun-*) SUN=true WX=false ;;
			on-*) SUN=false WX=true ;;
			both-*) SUN=true WX=true ;;
			*) SUN=unknown WX=unknown ;;
		esac
		case $cfg in *-chill) HARD=0 ;; *-hard) HARD=1 ;; *) HARD=unknown ;; esac
		sed -i -E "s/^const SUN_NEW_WORLDS := (true|false)/const SUN_NEW_WORLDS := $SUN/" sim/defs.gd
		sed -i -E "s/^const WEATHER_NEW_WORLDS := (true|false)/const WEATHER_NEW_WORLDS := $WX/" sim/weather_defs.gd
		case $cfg in *-hard) sed -i 's/^\(\t*\)s\.new_game(77)$/\1s.new_game(77)\n\1s.difficulty = Defs.Difficulty.HARD\n\1s.colony.difficulty = Defs.Difficulty.HARD/' tools/army_perf_ladder.gd ;; esac
		echo "WXARMY cfg=$cfg sun_new_worlds=$(grep -c '^const SUN_NEW_WORLDS := true' sim/defs.gd) weather_new_worlds=$(grep -c '^const WEATHER_NEW_WORLDS := true' sim/weather_defs.gd) hard=$(grep -cE '^\s*s\.difficulty = Defs\.Difficulty\.HARD' tools/army_perf_ladder.gd)" | tee -a "$LOG"
		if ! grep -qE "^const SUN_NEW_WORLDS := $SUN\b" sim/defs.gd || ! grep -qE "^const WEATHER_NEW_WORLDS := $WX\b" sim/weather_defs.gd \
			|| [ "$SUN" = unknown ] || [ "$(grep -cE '^\s*s\.difficulty = Defs\.Difficulty\.HARD' tools/army_perf_ladder.gd)" != "$HARD" ]; then
			echo "WXBENCH BAD cfg=$cfg is not what its name says (wanted sun=$SUN weather=$WX hard=$HARD)"
			exit 1
		fi
		timeout 1200 $G --headless --path . -s tools/army_perf_ladder.gd -- $ARGS --out=$OUT/army_$cfg >"$OUT/army_$cfg.log" 2>&1
		grep -aE "^ARMYPERF rung|^ARMY PERF|SCRIPT ERROR" "$OUT/army_$cfg.log" | sed -E 's/ (cpu|godot)=[^ ]*//g' | cut -c1-330 | tee -a "$LOG"
	done
	cp /tmp/wd_orig.gd sim/weather_defs.gd
	cp /tmp/defs_orig.gd sim/defs.gd
	cp /tmp/ladder_orig.gd tools/army_perf_ladder.gd
fi
ERRS=$(grep -ac "SCRIPT ERROR" "$LOG")
grep -a -m 10 "SCRIPT ERROR" "$LOG"
if [ "$ERRS" != "0" ] || [ "$MISSING" != 0 ]; then
	echo "WXBENCH BAD script_errors=$ERRS missing=$MISSING"
	exit 1
fi
echo "WXBENCH DONE script_errors=0"
