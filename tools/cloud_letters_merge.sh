#!/usr/bin/env bash
# Lane letters-merge: chains the existing cloud checks into one cloudtest job so the merge proof fits a small run
# budget. Every stage runs even if an earlier one failed; each stage's full output goes to merge_out/<stage>.log and
# the stage's own verdict lines are repeated in the SUMMARY block at the end (judge by those lines, not the exit code).
# STAGES (space separated, run in this order):
#   suite   tools/cloud_suite.sh (needs ./Godot_v4.7.2-stable_linux.x86_64 from --setup); also greps the suite log for
#           the letters / courier route numbers (LETTERS ..., ROUTE ..., GATE_US ...)
#   guide   tools/gen_helper_guide.gd (regenerates server/helper/src/guide.js; take it from the artifacts)
#   lshots  tools/cloud_letters_shots.sh under its own xvfb-run 2560x1600 screen (SGL setup installs xvfb)
#   cshots  tools/cloud_courier_shots.sh (xvfb-run when present)
#   gate    tools/cloud_server_gate.sh (downloads its own Godot)
#   perf    tools/cloud_lockstep_perf.sh with BASE_SHA (default 54495706 = lane/chat-gift, the letters base) REPS (3);
#           needs cloudtest --fetch-depth 0
#   letters tools/cloud_letters_xplat.sh (LMODE: record (default) | replay with FIXTURE=..., ALSO_RECORD passed on)
#   lxplat  tools/cloud_lockstep_xplat.sh replay of the committed fixtures (seed 11, town 3, army)
#   pvp     tools/cloud_army_pvp_xplat.sh (PvP on / off @57000)
# Run A (Linux): cloudtest --committed --timeout 60 --setup "$SGL" \
#   --artifacts "merge_out/**,suite_out/**,shots_letters/*.png,shots/*.png,gate_out/*.log" -- "STAGES='suite lshots cshots gate' bash tools/cloud_letters_merge.sh"
# Run B (Linux): cloudtest --committed --fetch-depth 0 --timeout 90 --setup "$SH" \
#   --artifacts "merge_out/**,perf_out/**,xplat_out/**" -- "STAGES='perf letters lxplat pvp' bash tools/cloud_letters_merge.sh"
# Run C (Windows): cloudtest --committed --os windows --timeout 40 --artifacts "merge_out/**,xplat_out/**" -- \
#   "STAGES=letters LMODE=replay FIXTURE=tools/fixtures/letters_xplat.json ALSO_RECORD=1 bash tools/cloud_letters_merge.sh"
set -u
STAGES=${STAGES:-suite}
OUT=merge_out
mkdir -p "$OUT"
G=./Godot_v4.7.2-stable_linux.x86_64
SUM=$OUT/summary.txt
: >"$SUM"
note() { echo "$*" | tee -a "$SUM"; }
for st in $STAGES; do
	t0=$(date +%s)
	L=$OUT/$st.log
	echo "=== stage $st start $(date -u +%H:%M:%S)"
	case "$st" in
		suite)
			bash tools/cloud_suite.sh >"$L" 2>&1
			note "[suite] $(grep -E '^summary:' "$L" | tail -1)"
			note "[suite] $(grep -E '^script errors:' "$L" | tail -1)"
			note "[suite] $(grep -E '^SUITE (OK|BAD)' "$L" | tail -1)"
			grep -E '^(FAIL|SKIP)' "$L" | head -20 | sed 's/^/[suite] /' | tee -a "$SUM"
			grep -E 'LETTERS |ROUTE|GATE_US|COURIER |worst' suite_out/suite.log 2>/dev/null | head -60 | sed 's/^/[suite] /' | tee -a "$SUM"
			;;
		guide)
			$G --headless --path . --import >/dev/null 2>&1
			$G --headless --path . -s tools/gen_helper_guide.gd >"$L" 2>&1
			mkdir -p "$OUT/guide"
			cp server/helper/src/guide.js "$OUT/guide/guide.js" 2>/dev/null
			note "[guide] $(tail -3 "$L" | tr '\n' ' ')"
			note "[guide] script errors: $(grep -c 'SCRIPT ERROR' "$L")"
			;;
		lshots)
			if command -v xvfb-run >/dev/null 2>&1; then
				xvfb-run -a -s "-screen 0 2560x1600x24" bash tools/cloud_letters_shots.sh >"$L" 2>&1   # big enough for 2560x1440
			else
				bash tools/cloud_letters_shots.sh >"$L" 2>&1
			fi
			grep -E 'LETTERS|SCRIPT ERROR|ERROR' "$L" | head -40 | sed 's/^/[lshots] /' | tee -a "$SUM"
			note "[lshots] pngs: $(ls shots_letters/*.png 2>/dev/null | wc -l)"
			;;
		cshots)
			bash tools/cloud_courier_shots.sh >"$L" 2>&1
			grep -E 'COURIER|SCRIPT ERROR|ERROR' "$L" | head -120 | sed 's/^/[cshots] /' | tee -a "$SUM"
			note "[cshots] pngs: $(ls shots/*.png 2>/dev/null | wc -l)"
			;;
		gate)
			bash tools/cloud_server_gate.sh >"$L" 2>&1
			note "[gate] $(grep -E 'SERVER GATE (OK|BAD)' "$L" | tail -1)"
			;;
		perf)
			BASE_SHA=${BASE_SHA:-54495706} REPS=${REPS:-3} bash tools/cloud_lockstep_perf.sh >"$L" 2>&1
			grep -E 'median|MEDIAN|ENDHASH|PERF ratio .*med' "$L" | head -40 | sed 's/^/[perf] /' | tee -a "$SUM"
			;;
		letters)
			MODE=${LMODE:-record} FIXTURE=${FIXTURE:-} ALSO_RECORD=${ALSO_RECORD:-} bash tools/cloud_letters_xplat.sh >"$L" 2>&1
			grep -E 'LETTERS (REC|XPLAT|travel|start|end|facts|counts|route)|recorder_match|script errors' "$L" | head -40 | sed 's/^/[letters] /' | tee -a "$SUM"
			;;
		lxplat)
			bash tools/cloud_lockstep_xplat.sh >"$L" 2>&1
			grep -E 'XPLAT \[.*\] (ok|BAD|runs equal)|end|^XPLAT (ok|BAD)|script errors' "$L" | head -40 | sed 's/^/[lxplat] /' | tee -a "$SUM"
			;;
		pvp)
			bash tools/cloud_army_pvp_xplat.sh >"$L" 2>&1
			grep -E 'PVP XPLAT|end|recorder_match|script errors' "$L" | head -20 | sed 's/^/[pvp] /' | tee -a "$SUM"
			;;
		*) note "[$st] unknown stage" ;;
	esac
	note "[$st] took $(( $(date +%s) - t0 )) s"
done
echo "=== SUMMARY"
cat "$SUM"
