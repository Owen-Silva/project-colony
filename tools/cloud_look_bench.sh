#!/usr/bin/env bash
# Lane look-lk8: the shared look-pass A/B bench (tools/look_bench.gd) on ONE runner (Linux, software GL under xvfb:
# relative numbers only). Builds <base-ref> and <lane-ref> as two side worktrees (both get THIS checkout's
# tools/look_bench.gd, so the bench itself never differs), then per scenario runs base lane lane base, LB_REPS times
# (ABBA: a runner that drifts over the run hits both sides alike). Every run gets a fresh user data dir.
#   bash tools/cloud_look_bench.sh <base-ref> <lane-ref>      ("." = this checkout's HEAD)
# env: LB_SCEN ("town s3 bigtown map")  LB_SECONDS (30 s recorded per run)  LB_REPS (2)  LB_RES (1280x720)
#      lane look-lk6: LB_SCEN may also hold amb:<set> entries (amb:birds amb:smoke amb:mist amb:all amb:none): the
#      look_bench.gd `amb` scenario with --amb=<set>, so one living layer (game/art/ambient.gd) at a time is benched
#      against base (base draws none and ignores the arg); each entry is its own scenario in the lines and the gate
#      lane sun-l5: wx:<kind> entries (wx:clear wx:rain wx:snow wx:fog): the look_bench.gd `wx` scenario with
#      --lbwx=<kind>: noon at home; every kind but clear runs today's storm (storm_t) on both sides and, on a side
#      that has game/weather_view.gd, forces <kind> on screen; so wx:snow / wx:fog = lane snow / fog vs base rain
#      LOOK_LANE_PATCH_B64: a base64 `git diff` applied on top of the lane tree only (smoke tests: a change that is
#      never pushed anywhere)
# Lines: LOOKBENCH RUN <scenario> <base1|lane1|..> <look_bench line>   every run
#        LOOKBENCH DELTA <scenario> <metric> base=<mean> lane=<mean> pct=<+-x.xx>   (+ = lane higher)
#        LOOKBENCH SPREAD <scenario> <metric> base=<min>..<max> lane=<min>..<max>   (the noise inside each side)
#        LOOKBENCH ZOOM map z<ppt> base=<ms> lane=<ms> pct=<+-x.xx>   (mean frame ms per map zoom, not gated)
#        LOOK BENCH GATE OK | LOOK BENCH GATE BAD <scenario:metric ...>
# Gate (Owen 12-11, max FPS): fps_avg of the lane within 3% of base (lane may be faster); low1_fps too, but only when
# the lane mean is also below the slowest base run (A/A noise up to 11%), else a NOISY line; worst_ms, art
# build ms and atlas bytes are reported, not gated. A missing number or more engine/script errors in lane = BAD.
# LOOKBENCH INVALID <why> (exit 2, no gate line): a side didn't import, or a run logged more than LB_MAX_ERR (5) errors.
# cloudtest --committed --display --fetch-depth 0 --timeout 60 --setup "<SGL>" -- "bash tools/cloud_look_bench.sh <base> ."
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
BASE_REF=${1:?usage: cloud_look_bench.sh <base-ref> <lane-ref>}
LANE_REF=${2:?usage: cloud_look_bench.sh <base-ref> <lane-ref>}
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
HERE=$PWD
SCEN=${LB_SCEN:-town s3 bigtown map}
SECS=${LB_SECONDS:-30}
REPS=${LB_REPS:-2}
RES=${LB_RES:-1280x720}
O=$HERE/look_bench_out
mkdir -p "$O"
: >"$O/results.txt"
lscpu | grep -E "Model name|^CPU\(s\)" || true
side_tree() {   # side ref -> worktree path on stdout
	local d=$HERE/../lb_$1 ref=$2
	[ "$ref" = "." ] && ref=HEAD
	rm -rf "$d"
	git worktree add -q --detach "$d" "$ref" >"$O/wt_$1.err" 2>&1 || { echo "LOOKBENCH no tree for $1 ($ref): $(head -2 "$O/wt_$1.err")" >&2; return 1; }
	mkdir -p "$d/tools"
	cp "$HERE/tools/look_bench.gd" "$d/tools/look_bench.gd"
	echo "$d"
}
B=$(side_tree base "$BASE_REF") || exit 1
L=$(side_tree lane "$LANE_REF") || exit 1
if [ -n "${LOOK_LANE_PATCH_B64:-}" ]; then
	echo "$LOOK_LANE_PATCH_B64" | base64 -d >"$O/lane.patch"
	git -C "$L" apply "$O/lane.patch" || { echo "LOOK BENCH GATE BAD lane-patch-did-not-apply"; exit 1; }
	echo "LOOKBENCH lane patch: $(git -C "$L" diff --stat | tail -1)"
fi
echo "LOOKBENCH base $(git -C "$B" log --oneline -1 | cut -c1-80)"
echo "LOOKBENCH lane $(git -C "$L" log --oneline -1 | cut -c1-80)$([ -n "${LOOK_LANE_PATCH_B64:-}" ] && echo ' + patch')"
# A side whose assets didn't import runs a different game (every missing sound logs errors), so its numbers mean
# nothing: import with a log (artifact: import_<side>_<try>.log), check that every committed *.import has its file,
# retry (3 tries), else INVALID.
invalid() { echo "LOOKBENCH INVALID $*"; exit 2; }
missing_imports() {   # tree -> the imported files that aren't there, one per line
	(cd "$1" && git ls-files -z '*.import' | xargs -0 grep -h '^path=' | sed -E 's#^path="res://(.*)"#\1#' | while read -r f; do [ -s "$f" ] || echo "$f"; done)
}
import_side() {   # side tree
	# Godot 4.7.2's --import crashes at random (exit 134, 5 of 14 clean imports, either commit): 2 in the threaded import
	# (most files missing: this was the "92 sfx missing" lane side), 3 at editor exit (every file there). So up to 3 tries.
	local try rc miss n why=""
	for try in 1 2 3; do
		(cd "$2" && timeout 600 $G --headless --path . --import >"$O/import_$1_$try.log" 2>&1)
		rc=$?
		miss=$(missing_imports "$2")
		n=$(printf '%s' "$miss" | grep -c .)
		echo "LOOKBENCH IMPORT $1 try=$try exit=$rc missing=$n$([ "$n" -gt 0 ] && echo " first=$(echo "$miss" | head -1)")"
		[ "$rc" = 0 ] && [ "$n" = 0 ] && return 0
		why="$1 import failed 3 times (exit $rc, $n files missing): $(grep -m1 -E 'ERROR|crash' "$O/import_$1_$try.log" | cut -c1-160)"
	done
	invalid "$why"
}
[ -n "$(git -C "$L" ls-files '*.import' | head -1)" ] || invalid "no committed *.import files to check the import with"
import_side base "$B"
import_side lane "$L"
args_of() {
	case $1 in
		town) echo "--seed=77 --bench=$SECS" ;;
		s3) echo "--seed=77 --bench=$SECS --bench-s3" ;;
		amb | amb:*) local set=${1#amb}; set=${set#:}; echo "--no-title --seed=77 --seconds=$SECS --amb=${set:-all}" ;;
		wx | wx:*) local k=${1#wx}; k=${k#:}; echo "--no-title --seed=77 --seconds=$SECS --lbwx=${k:-rain}" ;;
		*) echo "--no-title --seed=77 --seconds=$SECS" ;;
	esac
}
for S in $SCEN; do
	N=${S%%:*}      # the look_bench.gd scenario (amb:birds -> amb)
	F=${S//:/-}     # log file stem
	i=0
	for r in $(seq 1 "$REPS"); do
		for side in base lane lane base; do
			i=$((i + 1))
			D=$B; [ "$side" = lane ] && D=$L
			tag=$side$i
			U=$(mktemp -d)
			(cd "$D" && XDG_DATA_HOME=$U timeout $((SECS * 4 + 240)) $G --path . --rendering-driver opengl3 --resolution "$RES" \
				-s tools/look_bench.gd -- --scenario="$N" $(args_of "$S") >"$O/${F}_$tag.log" 2>&1)
			rm -rf "$U"
			grep -E "^LOOKBENCH ($N|art|END)" "$O/${F}_$tag.log" | while read -r line; do echo "LOOKBENCH RUN $S $tag ${line#LOOKBENCH }"; done
			grep -qE "^LOOKBENCH END $N" "$O/${F}_$tag.log" || echo "LOOKBENCH RUN $S $tag no END line (crash or timeout): $(grep -m1 -E 'SCRIPT ERROR|ERROR' "$O/${F}_$tag.log")"
			grep -E "^LOOKBENCH ($N |art |END )" "$O/${F}_$tag.log" | grep -vE "^LOOKBENCH $N (setup|missing)" | sed -E "s/^LOOKBENCH //" |
				awk -v s="$S" -v side="$side" '{
					kind = $1; for (j = 2; j <= NF; j++) { n = split($j, kv, "="); if (n == 2) {
						m = (kind == "art") ? "art_" kv[1] : (kind == "END" ? "end_" kv[1] : kv[1]);
						if (kv[2] ~ /^[0-9.]+$/) print s, side, m, kv[2] } } }' >>"$O/results.txt"
		done
	done
done
echo "SCRIPT ERROR lines: base $(cat "$O"/*_base*.log | grep -c 'SCRIPT ERROR') lane $(cat "$O"/*_lane*.log | grep -c 'SCRIPT ERROR')"
# More than a handful of errors in any run = a broken side, not a slow one: no gate from those numbers.
MAX_ERR=${LB_MAX_ERR:-5}
NOISE=$(awk -v m="$MAX_ERR" '$3 == "end_errors" && $4 > m { print $1 ":" $2 "=" $4 }' "$O/results.txt" | sort -u | head -4 | tr '\n' ' ')
[ -n "$NOISE" ] && invalid "more than $MAX_ERR errors in a run: $NOISE$(grep -hoE '^LOOKBENCH END .* first: .*' "$O"/*.log | sort -u | head -1 | cut -c1-200)"
awk -v scen="$SCEN" -v reps="$REPS" '
	{ k = $1 SUBSEP $3; v = $4 + 0
	  if ($2 == "base") { bs[k] += v; bn[k]++; if (!(k in bmin) || v < bmin[k]) bmin[k] = v; if (!(k in bmax) || v > bmax[k]) bmax[k] = v }
	  else { ls[k] += v; ln[k]++; if (!(k in lmin) || v < lmin[k]) lmin[k] = v; if (!(k in lmax) || v > lmax[k]) lmax[k] = v } }
	END {
		ns = split(scen, S, " "); bad = ""; want = 2 * reps
		split("fps_avg low1_fps worst_ms art_build_ms art_atlas_bytes", M, " ")
		for (i = 1; i <= ns; i++) {
			for (j = 1; j <= 5; j++) {
				k = S[i] SUBSEP M[j]
				if (bn[k] < want || ln[k] < want) { if (j <= 2) bad = bad " " S[i] ":" M[j] ":missing(" bn[k]+0 "/" ln[k]+0 ")"; continue }
				b = bs[k] / bn[k]; l = ls[k] / ln[k]; pct = (b > 0) ? (l - b) * 100 / b : 0
				fmt = (M[j] == "art_atlas_bytes") ? "%d" : "%.2f"
				printf "LOOKBENCH DELTA %s %s base=" fmt " lane=" fmt " pct=%+.2f\n", S[i], M[j], b, l, pct
				printf "LOOKBENCH SPREAD %s %s base=" fmt ".." fmt " lane=" fmt ".." fmt "\n", S[i], M[j], bmin[k], bmax[k], lmin[k], lmax[k]
				# low1_fps: A/A swung up to 11% on identical code (bigtown runs 3..9.5 fps), so it is BAD only when
				# the lane mean is also below the slowest base run; a 3% drop inside base noise prints NOISY instead
				if (j == 1 && pct < -3.0) bad = bad " " S[i] ":" M[j]
				if (j == 2 && pct < -3.0) { if (l < bmin[k]) bad = bad " " S[i] ":" M[j]; else printf "LOOKBENCH NOISY %s low1_fps pct=%+.2f inside base runs %.2f..%.2f (not gated)\n", S[i], pct, bmin[k], bmax[k] }
			}
			nz = split("z0.5 z1 z2 z3 z4 z6 z8", Z, " ")
			for (j = 1; j <= nz; j++) {
				k = S[i] SUBSEP Z[j]
				if (bn[k] > 0 && ln[k] > 0) printf "LOOKBENCH ZOOM %s %s base=%.2f lane=%.2f pct=%+.2f\n", S[i], Z[j], bs[k] / bn[k], ls[k] / ln[k], (ls[k] / ln[k] - bs[k] / bn[k]) * 100 / (bs[k] / bn[k])
			}
			k = S[i] SUBSEP "end_errors"
			if (ls[k] > bs[k]) bad = bad " " S[i] ":errors(base=" bs[k]+0 ",lane=" ls[k]+0 ")"
		}
		if (bad == "") print "LOOK BENCH GATE OK"; else print "LOOK BENCH GATE BAD" bad
	}' "$O/results.txt"
