#!/usr/bin/env bash
# L17 (v0.2.1 modern army): the bench and the tests, headless on cloud (cloudtest, Linux). Measures, never fixes.
# Prints one "ITEM <name> PASS|FAIL ..." line per item and a last "summary: N pass, M fail [...]" line.
# Judge by the summary and the FAIL lines, never the exit code. Raw logs and JSON go to l17_out/.
# PART (env): bench = items 1-6 (default), era = item 7 only (long: the progression player to era 2), all = both.
#  1 ladder 400/1000/2000 units (tools/l17_bench.gd --mode=ladder)        mean / p99 / worst per size
#  2 modern scene + the budget-table constants (--mode=modern)             army p99 < 8 ms, shells, consts
#  3 arms market scene, 12 shops / 8 requests / 32 deals, 10 days (--mode=market)
#  4 N=1 vs v0.2.0 and the 400-unit arena p99 vs v0.2.0, x3 interleaved, base and lane in this job
#  5 a v0.2.0 save (made from the tag here) loads (--mode=oldsave)
#  6 market save round trip + two-run hashes, modern and market, 2000 ticks (tests/test_l17_bench.gd)
#  7 era timing: game days to era 1 and era 2, seeds 1 / 7 / 11 Chill (tools/l17_era.gd), vs day 12-18 / 25-35
#   SH="sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip"
#   cloudtest --committed --timeout 60 --setup "$SH" --artifacts "l17_out/**" -- "bash tools/qa/cloud_army_l17.sh"
#   cloudtest --committed --timeout 60 --setup "$SH" --artifacts "l17_out/**" -- "PART=era bash tools/qa/cloud_army_l17.sh"
set -u
ROOT=$(pwd)
G="$ROOT/Godot_v4.7.2-stable_linux.x86_64"
OUT="$ROOT/l17_out"
PART=${PART:-bench}
ERA_WALL=${ERA_WALL:-50}
mkdir -p "$OUT"
PASSN=0
FAILN=0
FAILS=""
item() {   # item <name> <PASS|FAIL> <text>
	echo "ITEM $1 $2 $3"
	if [ "$2" = "PASS" ]; then PASSN=$((PASSN + 1)); else FAILN=$((FAILN + 1)); FAILS="$FAILS $1"; fi
}
num() {    # num <key> <line> -> the number after key= (or "")
	echo "$2" | grep -oE "$1=[-0-9.]+" | head -1 | cut -d= -f2
}
med3() {   # median of the numbers given
	printf "%s\n" "$@" | sort -g | awk '{a[NR]=$1} END {print a[int((NR + 1) / 2)]}'
}
echo "== L17 part=$PART cpus=$(nproc) sha=$(git rev-parse --short HEAD 2>/dev/null) cpu=$(lscpu 2>/dev/null | grep -m1 "Model name" | sed "s/.*: *//")"
$G --headless --path . --import >"$OUT/import.log" 2>&1
echo "import exit: $?"

if [ "$PART" = "bench" ] || [ "$PART" = "all" ]; then
	# --- 1 ladder ---
	timeout 900 $G --headless --path . -s tools/l17_bench.gd -- --mode=ladder --units=400,1000,2000 --ticks=900 >"$OUT/ladder.log" 2>&1
	echo "== ladder"; grep "^L17 " "$OUT/ladder.log"
	for u in 400 1000 2000; do
		L=$(grep "^L17 ladder-$u " "$OUT/ladder.log" | head -1)
		if [ -z "$L" ]; then item "1-ladder-$u" FAIL "missing (crash?)"
		elif echo "$L" | grep -q "^L17 ladder-$u PASS"; then item "1-ladder-$u" PASS "${L#L17 ladder-$u PASS }"
		else item "1-ladder-$u" FAIL "${L#L17 ladder-$u FAIL }"; fi
	done
	timeout 600 $G --headless --path . -s tools/l17_bench.gd -- --mode=ladder-prof --units=2000 --ticks=900 >"$OUT/ladder_prof.log" 2>&1
	echo "== army split at 2000 units (profiling pass, not the budget measurement)"; grep "^L17 army-split\|^L17 army-timeline\|^L17 army-p99-ticks\|SCRIPT ERROR" "$OUT/ladder_prof.log" | cut -c1-3000

	# --- 2 modern + constants ---
	timeout 900 $G --headless --path . -s tools/l17_bench.gd -- --mode=modern --ticks=1800 >"$OUT/modern.log" 2>&1
	echo "== modern"; grep "^L17 " "$OUT/modern.log"
	L=$(grep "^L17 modern " "$OUT/modern.log" | head -1)
	if [ -z "$L" ]; then item 2-modern FAIL "missing (crash?)"
	elif echo "$L" | grep -q "^L17 modern PASS"; then item 2-modern PASS "${L#L17 modern PASS }"
	else item 2-modern FAIL "${L#L17 modern FAIL }"; fi
	L=$(grep "^L17 modern-shells " "$OUT/modern.log" | head -1)
	if echo "$L" | grep -q " PASS "; then item 2-modern-shells PASS "${L#L17 modern-shells PASS }"; else item 2-modern-shells FAIL "${L:-missing}"; fi
	NC=$(grep -c "^L17 const-" "$OUT/modern.log")
	BADC=$(grep "^L17 const-" "$OUT/modern.log" | grep -v "^L17 const-[^ ]* PASS" | cut -d' ' -f2 | tr '\n' ' ')
	if [ "$NC" -gt 0 ] && [ -z "$BADC" ]; then item 2-budget-consts PASS "$NC constants as the budget table"
	else item 2-budget-consts FAIL "n=$NC bad=[$BADC]"; fi

	# --- 3 arms market ---
	timeout 1500 $G --headless --path . -s tools/l17_bench.gd -- --mode=market --days=10 >"$OUT/market.log" 2>&1
	echo "== market"; grep "^L17 " "$OUT/market.log"
	for k in setup mean worst slow; do
		L=$(grep "^L17 market-$k " "$OUT/market.log" | head -1)
		if [ -z "$L" ]; then item "3-market-$k" FAIL "missing (crash?)"
		elif echo "$L" | grep -q "^L17 market-$k PASS"; then item "3-market-$k" PASS "${L#L17 market-$k PASS }"
		else item "3-market-$k" FAIL "${L#L17 market-$k FAIL }"; fi
	done
	grep "^L17 market-over" "$OUT/market.log"
	# profiling pass (split of the slow tick by helper; informational, wrappers add a call layer)
	timeout 900 $G --headless --path . -s tools/l17_bench.gd -- --mode=market-prof --days=3 >"$OUT/market_prof.log" 2>&1
	echo "== market split (profiling pass, not the budget measurement)"; grep "^L17 market-split\|SCRIPT ERROR" "$OUT/market_prof.log" | cut -c1-1500

	# --- AB_REF=<full sha> (optional, informational, not items): the same ladder, ladder-prof and market runs at that
	# commit in this job, with this tree's bench harness, so a change is judged against its base on the same machine.
	if [ -n "${AB_REF:-}" ]; then
		A="${RUNNER_TEMP:-/tmp}/l17_ab"
		rm -rf "$A"
		git fetch -q --no-tags --depth=1 origin "$AB_REF" 2>"$OUT/ab_fetch.log" || git fetch -q --no-tags origin "$AB_REF" 2>>"$OUT/ab_fetch.log"
		if git worktree add -q --detach "$A" "$AB_REF" 2>"$OUT/ab_worktree.log"; then
			cp tools/l17_bench.gd "$A/tools/l17_bench.gd"
			cp tools/l17_compat.gd "$A/tools/l17_compat.gd"
			$G --headless --path "$A" --import >"$OUT/ab_import.log" 2>&1
			echo "== AB ref $(git -C "$A" rev-parse --short HEAD) (import exit $?)"
			timeout 900 $G --headless --path "$A" -s tools/l17_bench.gd -- --mode=ladder --units=400,1000,2000 --ticks=900 >"$OUT/ab_ladder.log" 2>&1
			grep "^L17 ladder-" "$OUT/ab_ladder.log" | sed 's/^/AB ref /'
			timeout 600 $G --headless --path "$A" -s tools/l17_bench.gd -- --mode=ladder-prof --units=2000 --ticks=900 >"$OUT/ab_ladder_prof.log" 2>&1
			grep "^L17 army-split\|^L17 army-timeline\|^L17 army-p99-ticks\|SCRIPT ERROR" "$OUT/ab_ladder_prof.log" | cut -c1-3000 | sed 's/^/AB ref /'
			timeout 1500 $G --headless --path "$A" -s tools/l17_bench.gd -- --mode=market --days=10 >"$OUT/ab_market.log" 2>&1
			grep "^L17 market-" "$OUT/ab_market.log" | sed 's/^/AB ref /'
			git worktree remove --force "$A" >/dev/null 2>&1
		else
			echo "AB ref worktree failed: $(head -c 300 "$OUT/ab_worktree.log")"
		fi
	fi

	# --- 4 + 5: v0.2.0 base in this job ---
	B="${RUNNER_TEMP:-/tmp}/l17_base"
	rm -rf "$B"
	git fetch -q --no-tags --depth=1 origin refs/tags/v0.2.0:refs/tags/v0.2.0 2>"$OUT/fetch.log" \
		|| git fetch -q --no-tags origin refs/tags/v0.2.0:refs/tags/v0.2.0 2>>"$OUT/fetch.log"
	if git worktree add -q --detach "$B" v0.2.0 2>"$OUT/worktree.log"; then
		BSHA=$(git -C "$B" rev-parse --short HEAD)
		cp tools/l17_compat.gd "$B/tools/l17_compat.gd"
		$G --headless --path "$B" --import >"$OUT/import_base.log" 2>&1
		echo "== base v0.2.0 at $BSHA (import exit $?)"
		# N=1, interleaved base / lane, x3
		BN=""; LN=""; BN99=""; LN99=""
		for r in 1 2 3; do
			lb=$(timeout 600 $G --headless --path "$B" -s tools/l17_compat.gd -- --mode=n1 --ticks=3000 --tag=base 2>&1 | grep "^L17N1" | head -1)
			ll=$(timeout 600 $G --headless --path . -s tools/l17_compat.gd -- --mode=n1 --ticks=3000 --tag=lane 2>&1 | grep "^L17N1" | head -1)
			echo "n1 run $r: $lb | $ll" | tee -a "$OUT/n1.log"
			BN="$BN $(num mean_us "$lb")"; LN="$LN $(num mean_us "$ll")"
			BN99="$BN99 $(num p99_us "$lb")"; LN99="$LN99 $(num p99_us "$ll")"
		done
		if [ "$(echo $BN | wc -w)" = 3 ] && [ "$(echo $LN | wc -w)" = 3 ]; then
			bm=$(med3 $BN); lm=$(med3 $LN)
			v=$(awk -v b="$bm" -v l="$lm" 'BEGIN {print (l <= b * 1.05) ? "PASS" : "FAIL"}')
			item 4-n1-vs-v020 "$v" "tick mean us median lane=$lm base=$bm (lane runs [$LN ] base runs [$BN ]; p99 lane [$LN99 ] base [$BN99 ]) rule lane<=base*1.05"
		else
			item 4-n1-vs-v020 FAIL "missing runs: base [$BN ] lane [$LN ]"
		fi
		# 400-unit arena p99, interleaved base / lane, x3 (tools/army_arena.gd is unchanged since v0.2.0)
		BP=""; LP=""; BA=""; LA=""
		for r in 1 2 3; do
			pb=$(timeout 600 $G --headless --path "$B" -s tools/army_arena.gd -- --perf=400 2>&1 | grep "^PERF .*units=400 " | head -1)
			pl=$(timeout 600 $G --headless --path . -s tools/army_arena.gd -- --perf=400 2>&1 | grep "^PERF .*units=400 " | head -1)
			echo "p400 run $r: base: $pb" | tee -a "$OUT/p400.log"
			echo "p400 run $r: lane: $pl" | tee -a "$OUT/p400.log"
			BP="$BP $(num p99 "$pb")"; LP="$LP $(num p99 "$pl")"; BA="$BA $(num avg "$pb")"; LA="$LA $(num avg "$pl")"
		done
		if [ "$(echo $BP | wc -w)" = 3 ] && [ "$(echo $LP | wc -w)" = 3 ]; then
			bm=$(med3 $BP); lm=$(med3 $LP)
			band=$(printf "%s\n" $BP $LP | sort -g | awk 'NR==1{lo=$1} {hi=$1} END {printf "%.3f-%.3f", lo, hi}')
			v=$(awk -v b="$bm" -v l="$lm" 'BEGIN {print (l <= b * 1.05) ? "PASS" : "FAIL"}')
			item 4-p400-vs-v020 "$v" "p99 ms median lane=$lm base=$bm band=$band (lane [$LP ] base [$BP ]; avg lane [$LA ] base [$BA ]) rule lane<=base*1.05"
		else
			item 4-p400-vs-v020 FAIL "missing runs: base [$BP ] lane [$LP ]"
		fi
		# 5: a v0.2.0 save, made by the tag, loads in the lane
		timeout 600 $G --headless --path "$B" -s tools/l17_compat.gd -- --mode=save --out="$OUT/v020_save.json" >"$OUT/save_base.log" 2>&1
		grep "^L17SAVE" "$OUT/save_base.log"
		if grep -q "^L17SAVE ok" "$OUT/save_base.log"; then
			timeout 600 $G --headless --path . -s tools/l17_bench.gd -- --mode=oldsave --in="$OUT/v020_save.json" >"$OUT/oldsave.log" 2>&1
			L=$(grep "^L17 oldsave " "$OUT/oldsave.log" | head -1)
			if echo "$L" | grep -q "^L17 oldsave PASS"; then item 5-v020-save-loads PASS "${L#L17 oldsave PASS }"
			else item 5-v020-save-loads FAIL "${L:-missing (crash?)}"; fi
		else
			item 5-v020-save-loads FAIL "the v0.2.0 save was not made: $(grep -m1 "^L17SAVE\|SCRIPT ERROR" "$OUT/save_base.log")"
		fi
		echo "base script errors: $(grep -c 'SCRIPT ERROR' "$OUT/save_base.log")"
		git worktree remove --force "$B" >/dev/null 2>&1
	else
		BSHA="none"
		item 4-n1-vs-v020 FAIL "no v0.2.0 worktree: $(head -c 300 "$OUT/fetch.log" "$OUT/worktree.log" | tr '\n' ' ')"
		item 4-p400-vs-v020 FAIL "no v0.2.0 worktree"
		item 5-v020-save-loads FAIL "no v0.2.0 worktree"
	fi

	# --- 6: market save round trip + two-run hashes (the test file) ---
	COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=test_l17_bench timeout 1200 $G --headless --path . -s tests/run_tests.gd >"$OUT/tests.log" 2>&1
	echo "== tests"; grep -E "^(FAIL|SKIP)|passed, .* failed|script errors" "$OUT/tests.log" | head -20
	S=$(grep -E "[0-9]+ passed, [0-9]+ failed" "$OUT/tests.log" | tail -1)
	P=$(echo "$S" | grep -oE "[0-9]+ passed" | grep -oE "[0-9]+"); F=$(echo "$S" | grep -oE "[0-9]+ failed" | grep -oE "[0-9]+")
	if [ -n "$S" ] && [ "${F:-1}" = 0 ] && [ "${P:-0}" -ge 3 ]; then item 6-hash-and-roundtrip PASS "$S"
	else item 6-hash-and-roundtrip FAIL "${S:-summary missing}; $(grep -m3 '^FAIL' "$OUT/tests.log" | tr '\n' ' ')"; fi
fi

if [ "$PART" = "era" ] || [ "$PART" = "all" ]; then
	# --- 7: era timing, the three seeds in parallel (2 vCPUs: timing here is game days, not CPU) ---
	pids=""
	for sd in 1 7 11; do
		timeout $(( (ERA_WALL + 3) * 60 )) $G --headless --path . -s tools/l17_era.gd -- --seed=$sd --diff=chill \
			--cap_days=45 --wall=$ERA_WALL --out=l17_out >"$OUT/era_s$sd.log" 2>&1 &
		pids="$pids $!"
	done
	for p in $pids; do wait "$p"; done
	for sd in 1 7 11; do
		grep -E "^(RUN|TREE|L17ERA|STUCK|PROGRESS)" "$OUT/era_s$sd.log" | cut -c1-400
		L=$(grep "^L17ERA " "$OUT/era_s$sd.log" | head -1)
		if [ -z "$L" ]; then item "7-era-s$sd" FAIL "missing (crash or timeout)"; continue; fi
		e1=$(num era1_day "$L"); e2=$(num era2_day "$L")
		v=$(awk -v a="$e1" -v b="$e2" 'BEGIN {print (a >= 12 && a <= 18 && b >= 25 && b <= 35) ? "PASS" : "FAIL"}')
		item "7-era-s$sd" "$v" "era1 day $e1 (plan 12-18), era2 day $e2 (plan 25-35); ${L#L17ERA }"
	done
fi

SE=$(ls "$OUT"/*.log | grep -v "/import" | xargs cat 2>/dev/null | grep -c "SCRIPT ERROR")
if [ "$SE" = 0 ]; then item 0-script-errors PASS "none"; else item 0-script-errors FAIL "$SE"; ls "$OUT"/*.log | grep -v "/import" | xargs grep -h -A3 "SCRIPT ERROR" | head -30; fi
echo "summary: $PASSN pass, $FAILN fail${FAILS:+ [$FAILS ]} part=$PART base=${BSHA:-n/a}"
