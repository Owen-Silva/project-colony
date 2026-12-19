#!/usr/bin/env bash
# Lane look-lk3: the zoomed-out fullscreen frame-time A/B for the terrain shader (Owen's max-FPS rule).
# Method: one runner (Linux, software GL under xvfb: relative numbers only); BASE and LANE as two side worktrees;
# game/bench.gd on Owen's gen-2 seed with the whole run at ONE fixed zoom (--bench-zoom: no map phase) in a 1920x1080
# window (the fullscreen pixel count); per zoom ABBA (base lane lane base) so runner drift hits both sides alike.
# Frame time = 1000 / avg_fps of the BENCH result line; the far-view p50 / p95 ms of the BENCH far line ride along.
#   bash tools/cloud_look_lk3_zoom.sh <base-ref> <lane-ref>      ("." = this checkout's HEAD)
# cloudtest --committed --display --fetch-depth 0 --timeout 60 --artifacts "look_lk3_zoom/**" --setup "<SGL>" -- "bash tools/cloud_look_lk3_zoom.sh <base> ."
# env: LZ_ZOOMS ("0.5 0.25 1")  LZ_SECONDS (30)  LZ_RES (1920x1080)  LZ_SEED (1044246578)
# Lines: LK3ZOOM RUN <zoom> <side> ms=<frame ms> <BENCH result / far fields>
#        LK3ZOOM DELTA <zoom> ms base=<mean> lane=<mean> pct=<+-x.xx>   (+ = lane slower)
#        LK3ZOOM GATE OK | LK3ZOOM GATE BAD <zoom ...>   (lane mean frame ms within 3% of base; a missing number = BAD)
set -u
RES=${LZ_RES:-1920x1080}
# Always our own xvfb screen at RES (cloudtest --display's screen may be smaller and clamp the window).
if [ -z "${LZ_IN_XVFB:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	LZ_IN_XVFB=1 exec xvfb-run -a -s "-screen 0 ${RES}x24" bash "$0" "$@"
fi
echo "LK3ZOOM screen ${RES} own_xvfb=${LZ_IN_XVFB:-0} DISPLAY=${DISPLAY:-none}"
BASE_REF=${1:?usage: cloud_look_lk3_zoom.sh <base-ref> <lane-ref>}
LANE_REF=${2:?usage: cloud_look_lk3_zoom.sh <base-ref> <lane-ref>}
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
HERE=$PWD
ZOOMS=${LZ_ZOOMS:-0.5 0.25 1}
SECS=${LZ_SECONDS:-30}
SEED=${LZ_SEED:-1044246578}
O=$HERE/look_lk3_zoom
mkdir -p "$O"
: >"$O/results.txt"
lscpu | grep -E "Model name|^CPU\(s\)" || true
side_tree() {   # side ref -> worktree path on stdout
	local d=$HERE/../lz_$1 ref=$2
	[ "$ref" = "." ] && ref=HEAD
	rm -rf "$d"
	git worktree add -q --detach "$d" "$ref" >"$O/wt_$1.err" 2>&1 || { echo "LK3ZOOM no tree for $1 ($ref): $(head -2 "$O/wt_$1.err")" >&2; return 1; }
	(cd "$d" && timeout 600 "$G" --headless --path . --import >/dev/null 2>&1)
	echo "$d"
}
TB=$(side_tree base "$BASE_REF") || exit 1
TL=$(side_tree lane "$LANE_REF") || exit 1
echo "LK3ZOOM base $(git -C "$TB" log --oneline -1 | cut -c1-70)"
echo "LK3ZOOM lane $(git -C "$TL" log --oneline -1 | cut -c1-70)"
one() {   # zoom side tree tag
	local log=$O/run_$1_$4.log ud
	ud=$(mktemp -d)
	(cd "$3" && XDG_DATA_HOME=$ud timeout 400 "$G" --path . --seed=$SEED --worldgen=2 --bench=$SECS --bench-zoom=$1 \
		--resolution "$RES" --rendering-driver opengl3 >"$log" 2>&1)
	rm -rf "$ud"
	local fps far
	fps=$(grep -ao "avg_fps=[0-9.]*" "$log" | tail -1 | cut -d= -f2)
	far=$(grep -a "BENCH far:" "$log" | tail -1 | grep -oE "p50=[0-9.]+ p95=[0-9.]+")
	local ms=NA
	[ -n "$fps" ] && ms=$(awk -v f="$fps" 'BEGIN { if (f > 0) printf "%.3f", 1000 / f; else print "NA" }')
	echo "$1 $2 $ms" >>"$O/results.txt"
	echo "LK3ZOOM RUN $1 $4 ms=$ms avg_fps=${fps:-NA} ${far:-p50=NA p95=NA} errs=$(grep -c 'SCRIPT ERROR\|SHADER ERROR' "$log")"
}
for z in $ZOOMS; do
	one "$z" base "$TB" base1
	one "$z" lane "$TL" lane1
	one "$z" lane "$TL" lane2
	one "$z" base "$TB" base2
done
bad=""
for z in $ZOOMS; do
	line=$(awk -v z="$z" '$1 == z && $3 != "NA" { s[$2] += $3; n[$2]++ }
		END { if (n["base"] < 2 || n["lane"] < 2) { print "NA"; exit }
		      b = s["base"] / n["base"]; l = s["lane"] / n["lane"]
		      printf "base=%.3f lane=%.3f pct=%+.2f", b, l, (l - b) / b * 100 }' "$O/results.txt")
	echo "LK3ZOOM DELTA $z ms $line"
	if [ "$line" = "NA" ]; then bad="$bad $z:missing"
	else
		pct=$(echo "$line" | grep -oE "pct=[-+0-9.]+" | cut -d= -f2)
		awk -v p="$pct" 'BEGIN { exit !(p > 3.0) }' && bad="$bad $z:+${pct}%"
	fi
done
if [ -z "$bad" ]; then echo "LK3ZOOM GATE OK"; else echo "LK3ZOOM GATE BAD$bad"; fi
