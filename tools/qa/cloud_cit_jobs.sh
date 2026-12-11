#!/usr/bin/env bash
# v0.2.1 jobs soak (lane v021-J6), cloud only (Linux or Windows; never run Godot on the laptop):
#   cloudtest --committed --timeout 50 --setup "<unzip + godot>" --artifacts "qa_out/**" -- "bash tools/qa/cloud_cit_jobs.sh"
#   cloudtest --committed --os windows --timeout 50 --artifacts "qa_out/**" -- "bash tools/qa/cloud_cit_jobs.sh"
# For each seed (SEEDS, default "1 7 11"), with tools/cit_jobs_measure.gd (one CITJOBS DAY line + invariants a day):
#   A  jobs on, DAYS days straight (timed: citizens + market ms), saves at day SAVE_DAY
#   B  the same again                                  -> runs_equal: every day's hash A == B
#   C  load A's day-SAVE_DAY save, run to DAYS         -> round_trip: the load hash and days SAVE_DAY+1..DAYS == A
#   D  jobs off on this tree, OFF_DAYS days, saved     -> off_control: every day's hash and the final save == E,
#   E  jobs off on BASE (8e3c6c32, jobs code present,      no "jobs" key in D's save
#      switched off through HostColony.jobs_new_worlds; see "BASE" below)
#   invariants: tools/qa/cit_jobs_check.gd every day in A B C D (money, food, stock, ledger, hired, study, landlord,
#   seats, ints, jobs_off); 0 failures. EXPECT_HIRES=1 (or --expect-hires) also fails a seed whose run A hired nobody.
#   unit: tests/test_citizens_jobs*.gd (COLONY_TEST_ONLY=citizens_jobs) first, unless UNIT=0.
# Prints PASS/FAIL per check and seed, a per-seed table (A's SUMMARY) and the last line CIT_JOBS OK | CIT_JOBS FAIL n.
# Everything lands in qa_out/ (logs, per-day hash lists, saves). Hires are reported, not required, without
# EXPECT_HIRES: organic hiring is 0 until v021-jobsbal. The ms are measured with P runs in parallel (P = nproc).
#
# BASE (the jobs-off control anchor). off_control promises a jobs-off world (an old save) plays exactly as before the
# jobs work. It was d6920264 (before J2); since 2026-12-11 it is 8e3c6c32. Proof chain (cloud runs of this script with
# BASE / SHAS / SEEDS overrides via tools/qa/offctl_bisect.sh; ids are cloudtest run ids):
#   d6920264 == 9a3574ec  jobs off, seeds 1/7/11 (20261211-202947-fef738). 9a3574ec already holds the J2+ jobs code,
#                         so with jobs off the jobs code leaks nothing into the world.
#   2e736226 (armyview2 merge) vs its first parent 9a3574ec: differs only by army ladder2/3, seed 11 from day 21, day-30
#                         save byte-identical (transient) (20261211-204005-8dd3e0, 20261211-213403-63f5b8). Intended;
#                         fixtures re-recorded in that merge.
#   c3b713ab (ladder4/5 merge) vs its first parent 3b76394f: differs only by army ladder4/5 (morale every MORALE_K=2 s,
#                         re-pick cap REPICK_NEAR), all seeds from day 6, save different (20261211-213300-f6d51a).
#                         Intended; fixtures re-recorded in that merge.
#   8e3c6c32 == 70dc3584 (+ probe tool only) jobs off, seeds 1/7/11, CIT_JOBS OK (20261211-213403-63f5b8).
# Rule for moving BASE: only when a merge INTENTIONALLY changes every world and re-records the fixtures (never to hide
# a jobs leak). Bisect the drift to that merge alone (vs its first parent, all seeds, tools/qa/offctl_bisect.sh), show
# the old BASE == the merge's first parent and the new BASE == the tip with jobs off, then set BASE to that merge (or
# a later first-parent commit with the same proof) and add the runs to this chain.
# Nothing here needs a BASE without jobs code: the measure tool and checker read the jobs setting dynamically and
# turn jobs off on a tree that has them; off_no_jobs_key and the invariants check D (this tree) only, E is shown.
set -u
BASE=${BASE:-8e3c6c32}
SEEDS=${SEEDS:-1 7 11}
DAYS=${DAYS:-60}
SAVE_DAY=${SAVE_DAY:-30}
OFF_DAYS=${OFF_DAYS:-30}
DIFF=${DIFF:-1}
UNIT=${UNIT:-1}
EXPECT_HIRES=${EXPECT_HIRES:-0}
for a in "$@"; do [ "$a" = "--expect-hires" ] && EXPECT_HIRES=1; done
OUT=qa_out
mkdir -p "$OUT"
ABS=$PWD

REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
GD=../godot_dl
case "$(uname -s)" in
	Linux*) OSN=linux; ZIP=Godot_v4.7.2-stable_linux.x86_64.zip; G=$GD/Godot_v4.7.2-stable_linux.x86_64 ;;
	MINGW*|MSYS*|CYGWIN*) OSN=windows; ZIP=Godot_v4.7.2-stable_win64.exe.zip; G=$GD/Godot_v4.7.2-stable_win64_console.exe ;;
	*) echo "unknown OS $(uname -s)"; echo "CIT_JOBS FAIL 1"; exit 1 ;;
esac
if [ "$OSN" = "linux" ] && [ -x "$PWD/Godot_v4.7.2-stable_linux.x86_64" ]; then
	G=$PWD/Godot_v4.7.2-stable_linux.x86_64           # from the cloudtest --setup
fi
if [ ! -f "$G" ]; then
	mkdir -p "$GD"
	curl -sSL -o "$GD/g.zip" "$REL/$ZIP" || { echo "godot download failed"; echo "CIT_JOBS FAIL 1"; exit 1; }
	if command -v unzip >/dev/null 2>&1; then
		unzip -q -o "$GD/g.zip" -d "$GD"
	elif [ "$OSN" != "windows" ]; then
		python3 -m zipfile -e "$GD/g.zip" "$GD"
	else
		powershell -NoProfile -Command "Expand-Archive -Force -Path '$(cd "$GD" && pwd -W)/g.zip' -DestinationPath '$(cd "$GD" && pwd -W)'"
	fi
	chmod +x "$G" 2>/dev/null
fi
[ -f "$G" ] || { echo "godot binary missing: $G"; echo "CIT_JOBS FAIL 1"; exit 1; }
G=$(cd "$(dirname "$G")" && pwd)/$(basename "$G")
# Godot's own paths (the saves): a Windows path on Windows.
gpath() { if [ "$OSN" = "windows" ]; then (cd "$(dirname "$1")" && echo "$(pwd -W)/$(basename "$1")"); else echo "$1"; fi; }
P=$(nproc 2>/dev/null || echo 2)
[ "$P" -ge 1 ] 2>/dev/null || P=2
echo "os=$OSN cpus=$P godot=$G seeds=[$SEEDS] days=$DAYS save_day=$SAVE_DAY off_days=$OFF_DAYS diff=$DIFF expect_hires=$EXPECT_HIRES"
echo "lane: $(git log --oneline -1 | cut -c1-120)"

# Hang guard (as tools/cloud_lockstep_xplat.sh): kill Godot at a parse / compile error or after GD_MAX_MIN minutes.
GD_MAX_MIN=${GD_MAX_MIN:-40}
gd_run() {
	local log=$1 pid n=0
	shift
	"$G" "$@" >"$log" 2>&1 &
	pid=$!
	while kill -0 "$pid" 2>/dev/null; do
		sleep 2
		n=$((n + 2))
		if grep -q "Parse Error\|Compile Error" "$log" 2>/dev/null; then
			kill -9 "$pid" 2>/dev/null
			echo "GUARD FAIL parse error, Godot killed: $log"
			grep -m3 -A2 "Parse Error\|Compile Error" "$log"
			break
		fi
		if [ "$n" -ge $((GD_MAX_MIN * 60)) ]; then
			kill -9 "$pid" 2>/dev/null
			echo "GUARD FAIL no exit after $GD_MAX_MIN min, Godot killed: $log"
			break
		fi
	done
	wait "$pid" 2>/dev/null
	return 0
}

T0=$(date +%s)
"$G" --headless --path . --import >"$OUT/import_lane.log" 2>&1

# Base tree (jobs-off control): a detached worktree of BASE with this lane's tool + checker copied in.
BD=$(cd .. && pwd)/citjobs_base
rm -rf ../citjobs_full "$BD"
if git clone -q https://github.com/Owen-Silva/project-colony.git ../citjobs_full && \
		git -C ../citjobs_full worktree add -q --detach "$BD" "$BASE"; then
	mkdir -p "$BD/tools/qa"
	cp tools/cit_jobs_measure.gd "$BD/tools/cit_jobs_measure.gd"
	cp tools/qa/cit_jobs_check.gd "$BD/tools/qa/cit_jobs_check.gd"
	(cd "$BD" && "$G" --headless --path . --import >"$ABS/$OUT/import_base.log" 2>&1)
	echo "base: $(git -C "$BD" log --oneline -1 | cut -c1-120)"
else
	echo "base: checkout of $BASE FAILED"
	BD=""
fi

FAILS=0
pass() { echo "PASS $*"; }
fail() { echo "FAIL $*"; FAILS=$((FAILS + 1)); }

if [ "$UNIT" = "1" ]; then
	COLONY_TEST_ONLY=citizens_jobs COLONY_TEST_LOCK=0 gd_run "$OUT/unit.log" --headless --path . -s tests/run_tests.gd
	US=$(grep -E "^[0-9]+ passed, [0-9]+ failed" "$OUT/unit.log" | tail -1)
	UE=$(grep -c "SCRIPT ERROR" "$OUT/unit.log" 2>/dev/null); UE=${UE:-0}
	grep -E "^\s*FAIL" "$OUT/unit.log" | head -20
	echo "unit summary: ${US:-<missing>} script errors: $UE"
	if [ -n "$US" ] && echo "$US" | grep -qE "^[0-9]+ passed, 0 failed" && [ "$UE" = "0" ]; then
		pass "unit tests/test_citizens_jobs*.gd"
	else
		fail "unit tests/test_citizens_jobs*.gd"
	fi
fi

# run <tag> <dir> <args...>: one measure run, log in qa_out/<tag>.log, at most P at once.
run() {
	local tag=$1 dir=$2
	shift 2
	while [ "$(jobs -rp | wc -l)" -ge "$P" ]; do wait -n 2>/dev/null || sleep 2; done
	(cd "$dir" && gd_run "$ABS/$OUT/$tag.log" --headless --path . -s tools/cit_jobs_measure.gd -- "$@") &
}
EH=""
[ "$EXPECT_HIRES" = "1" ] && EH="--expect-hires"
for sd in $SEEDS; do
	run "A_s$sd" "$ABS" --seed=$sd --days=$DAYS --jobs=1 --diff=$DIFF --save-day=$SAVE_DAY --save-to="$(gpath "$ABS/$OUT/A_s${sd}_d$SAVE_DAY.json")" $EH
done
for sd in $SEEDS; do
	run "B_s$sd" "$ABS" --seed=$sd --days=$DAYS --jobs=1 --diff=$DIFF
	run "D_s$sd" "$ABS" --seed=$sd --days=$OFF_DAYS --jobs=0 --diff=$DIFF --time=0 --save-day=$OFF_DAYS --save-to="$(gpath "$ABS/$OUT/D_s${sd}_d$OFF_DAYS.json")"
	[ -n "$BD" ] && run "E_s$sd" "$BD" --seed=$sd --days=$OFF_DAYS --jobs=0 --diff=$DIFF --time=0 --save-day=$OFF_DAYS --save-to="$(gpath "$ABS/$OUT/E_s${sd}_d$OFF_DAYS.json")"
done
# C needs A's save: wait for each A, then load.
for sd in $SEEDS; do
	SV="$OUT/A_s${sd}_d$SAVE_DAY.json"
	while [ ! -f "$SV" ] && ! grep -q "^CITJOBS SUMMARY\|GUARD FAIL\|SCRIPT ERROR" "$OUT/A_s$sd.log" 2>/dev/null; do
		sleep 5
	done
	z0=-1
	while [ -f "$SV" ] && [ "$(wc -c <"$SV")" != "$z0" ]; do z0=$(wc -c <"$SV"); sleep 3; done   # written out
	run "C_s$sd" "$ABS" --seed=$sd --days=$DAYS --load="$(gpath "$ABS/$OUT/A_s${sd}_d$SAVE_DAY.json")"
done
wait
echo "runs done in $(( $(date +%s) - T0 )) s"

cnt() { local n; n=$(grep -cE "$1" "$2" 2>/dev/null); echo "${n:-0}"; }
hashes() { grep -E "^CITJOBS DAY d=" "$1" 2>/dev/null | sed -E 's/^CITJOBS DAY d=([0-9]+) .* hash=(-?[0-9]+).*/\1 \2/'; }
summ() { grep -E "^CITJOBS SUMMARY" "$1" 2>/dev/null | tail -1; }
field() { echo "$1" | tr ' ' '\n' | grep -E "^$2=" | head -1 | cut -d= -f2-; }

ROWS=()
for sd in $SEEDS; do
	echo "== seed $sd"
	for tag in A B C D E; do
		L="$OUT/${tag}_s$sd.log"
		[ -f "$L" ] || continue
		hashes "$L" >"$OUT/${tag}_s$sd.hashes"
		echo "$tag: $(summ "$L" | cut -c1-900)"
		grep -E "^CITJOBS INV d=[0-9]+ FAIL" "$L" | head -8 | sed "s/^/$tag /"
		e=$(cnt "SCRIPT ERROR" "$L")
		[ "$e" != "0" ] && { echo "$tag script errors: $e"; grep -m3 -A3 "SCRIPT ERROR" "$L"; }
	done
	# runs complete + no script errors
	bad=""
	for tag in A B C D; do
		L="$OUT/${tag}_s$sd.log"
		[ -n "$(summ "$L")" ] || bad="$bad $tag:no-summary"
		[ "$(cnt "SCRIPT ERROR" "$L")" != "0" ] && bad="$bad $tag:script-errors"
	done
	[ -z "$bad" ] && pass "runs_complete seed $sd" || fail "runs_complete seed $sd:$bad"
	# (a) runs equal
	na=$(wc -l <"$OUT/A_s$sd.hashes")
	if [ "$na" -eq "$DAYS" ] && cmp -s "$OUT/A_s$sd.hashes" "$OUT/B_s$sd.hashes"; then
		pass "runs_equal seed $sd ($na days, final $(tail -1 "$OUT/A_s$sd.hashes" | cut -d' ' -f2))"
	else
		fail "runs_equal seed $sd (A $na days, B $(wc -l <"$OUT/B_s$sd.hashes") days, first diff: $(diff "$OUT/A_s$sd.hashes" "$OUT/B_s$sd.hashes" | grep -m1 '^[<>]'))"
	fi
	# (b) save / load round trip
	h_save=$(grep -E "^CITJOBS SAVED d=$SAVE_DAY " "$OUT/A_s$sd.log" | sed -E 's/.*hash=(-?[0-9]+).*/\1/')
	h_load=$(grep -E "^CITJOBS START" "$OUT/C_s$sd.log" 2>/dev/null | sed -E 's/.*hash=(-?[0-9]+).*/\1/')
	awk -v d=$SAVE_DAY '$1 > d' "$OUT/A_s$sd.hashes" >"$OUT/A_s${sd}_tail.hashes"
	nc=$(wc -l <"$OUT/C_s$sd.hashes")
	if [ -n "$h_save" ] && [ "$h_save" = "$h_load" ] && [ "$nc" -eq $((DAYS - SAVE_DAY)) ] && cmp -s "$OUT/A_s${sd}_tail.hashes" "$OUT/C_s$sd.hashes"; then
		pass "round_trip seed $sd (load hash $h_load, days $((SAVE_DAY + 1))..$DAYS equal)"
	else
		fail "round_trip seed $sd (saved ${h_save:-none} loaded ${h_load:-none}, C $nc days, first diff: $(diff "$OUT/A_s${sd}_tail.hashes" "$OUT/C_s$sd.hashes" | grep -m1 '^[<>]'))"
	fi
	# (c) jobs-off control vs BASE
	DS="$OUT/D_s${sd}_d$OFF_DAYS.json"
	ES="$OUT/E_s${sd}_d$OFF_DAYS.json"
	if [ -z "$BD" ]; then
		fail "off_control seed $sd (no base checkout)"
	elif [ "$(wc -l <"$OUT/D_s$sd.hashes")" -eq "$OFF_DAYS" ] && cmp -s "$OUT/D_s$sd.hashes" "$OUT/E_s$sd.hashes" && [ -f "$DS" ] && cmp -s "$DS" "$ES"; then
		pass "off_control seed $sd ($OFF_DAYS days, hashes + save bytes == $BASE)"
	else
		fail "off_control seed $sd (D $(wc -l <"$OUT/D_s$sd.hashes") days, E $(wc -l <"$OUT/E_s$sd.hashes" 2>/dev/null) days, save $(cmp -s "$DS" "$ES" && echo same || echo DIFFERENT), first diff: $(diff "$OUT/D_s$sd.hashes" "$OUT/E_s$sd.hashes" | grep -m1 '^[<>]'))"
	fi
	if [ -f "$DS" ] && ! grep -q '"jobs":' "$DS" && ! grep -q '"jobs"' "$DS"; then
		pass "off_no_jobs_key seed $sd"
	else
		fail "off_no_jobs_key seed $sd (save missing or holds a \"jobs\" key)"
	fi
	# (d) daily invariants (A B C D; E = base, shown only)
	ninv=0
	for tag in A B C D; do
		ninv=$((ninv + $(cnt "^CITJOBS INV d=[0-9]+ FAIL" "$OUT/${tag}_s$sd.log")))
	done
	nok=$(cat "$OUT"/[ABCD]_s$sd.log 2>/dev/null | grep -cE "^CITJOBS INV d=[0-9]+ ok")
	[ "$ninv" -eq 0 ] && [ "$nok" -gt 0 ] && pass "invariants seed $sd ($nok checked days clean)" || \
		fail "invariants seed $sd ($ninv failure lines, $nok clean days; names: $(grep -hoE "^CITJOBS INV d=[0-9]+ FAIL [a-z_]+" "$OUT"/[ABCD]_s$sd.log | awk '{print $5}' | sort | uniq -c | tr -s ' ' | tr '\n' ' '))"
	SA=$(summ "$OUT/A_s$sd.log")
	hires=$(field "$SA" hires)
	if [ "$EXPECT_HIRES" = "1" ]; then
		[ "${hires:-0}" -gt 0 ] 2>/dev/null && pass "hires seed $sd ($hires)" || fail "hires seed $sd (${hires:-none}: --expect-hires)"
	else
		echo "INFO hires seed $sd: ${hires:-none} (not required without --expect-hires)"
	fi
	ROWS+=("$(printf '%-5s %6s %6s %6s %6s %6s %6s %5s %8s %6s %10s %10s %10s %6s %4s %s' "$sd" "$(field "$SA" people)" "$(field "$SA" working)" \
		"$(field "$SA" hired)" "$(field "$SA" studying)" "$(field "$SA" kids)" "${hires:-?}" "$(field "$SA" posts)" \
		"$(field "$SA" school)" "$(field "$SA" houses)" "$(field "$SA" cm_mean_ms)" "$(field "$SA" cm_p99_ms)" \
		"$(field "$SA" cm_worst_ms)" "$(field "$SA" step_mean_ms)" "$(field "$SA" era)" "$(field "$SA" era_days)")")
done

echo "== per-seed (run A, day $DAYS; cm = citizens + market ms a tick, budget 0.10 mean / 0.40 worst)"
printf '%-5s %6s %6s %6s %6s %6s %6s %5s %8s %6s %10s %10s %10s %6s %4s %s\n' seed people work hired study kids hires posts school houses cm_mean cm_p99 cm_worst step era era_days
for r in "${ROWS[@]}"; do echo "$r"; done
echo "Windows/Linux compare: final hashes per run = the last line of qa_out/<run>_s<seed>.hashes"
for sd in $SEEDS; do echo "final seed $sd: A=$(tail -1 "$OUT/A_s$sd.hashes" | cut -d' ' -f2) D=$(tail -1 "$OUT/D_s$sd.hashes" | cut -d' ' -f2)"; done
echo "total $(( $(date +%s) - T0 )) s"
if [ "$FAILS" -eq 0 ]; then
	echo "CIT_JOBS OK"
else
	echo "CIT_JOBS FAIL $FAILS"
fi
