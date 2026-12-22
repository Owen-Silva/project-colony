#!/usr/bin/env bash
# Lane sun-l7, the sunqa gate (cloudtest --display; check 4 needs --fetch-depth 0): the sun and the weather through the
# real buttons, every text held against the sim. Checks: 1 Sleep button and dawn, 3 rain walking home (chip, screen, slow,
# map), 3b hover text and overview, 5 dusk and dawn edges (tools/qa/sunqa.gd at both sizes); 2 two clients 6000 tiles
# apart (tools/qa/sunqa_mp.gd); 4 the old save plays the same ticks as on OLD_SHA (tools/qa/sunqa_old.gd; default the
# parent of the live-weather merge), and OLD_PAIRS="a:b ..." compares older commits with each other; and
# tests/test_sunqa.gd. SQ_PARTS picks some of "unit old sp mp". Ends with "SUNQA GATE OK|BAD ...".
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
PARTS=${SQ_PARTS:-unit old sp mp}
OUT=$PWD/sunqa_out
mkdir -p "$OUT/shots"
bad=""
bash tools/godot_import.sh "$G" . "$OUT/import.log" || { echo "SUNQA GATE BAD import"; exit 1; }
for P in $PARTS; do case $P in
unit)
	COLONY_TEST_ONLY=test_sunqa timeout 900 "$G" --headless --path . -s tests/run_tests.gd > "$OUT/unit.log" 2>&1
	grep -E "FAIL|SCRIPT ERROR|Parse Error|passed" "$OUT/unit.log" | tail -15
	N=$(grep -oE "[0-9]+ passed" "$OUT/unit.log" | tail -1 | cut -d' ' -f1)
	{ [ "${N:-0}" -ge 2 ] && ! grep -qE "^ *FAIL|SCRIPT ERROR" "$OUT/unit.log"; } || bad="$bad unit"
	;;
old)
	"$G" --headless --path . -s tools/qa/sunqa_old.gd > "$OUT/old_head.log" 2>&1
	grep "^SUNOLDINFO" "$OUT/old_head.log"
	grep "^SUNOLD " "$OUT/old_head.log" > "$OUT/old_head.txt"
	for B in ${OLD_SHA:-d1749df5b}; do
		git worktree add -q "/tmp/old_$B" "$B" && cp tools/qa/sunqa_old.gd "/tmp/old_$B/tools/qa/"
		"$G" --headless --path "/tmp/old_$B" --import >/dev/null 2>&1
		"$G" --headless --path "/tmp/old_$B" -s tools/qa/sunqa_old.gd > "$OUT/old_$B.log" 2>&1
		grep "^SUNOLD " "$OUT/old_$B.log" > "$OUT/old_$B.txt"
		n=$(wc -l < "$OUT/old_$B.txt")
		if [ "$n" = 25 ] && cmp -s "$OUT/old_$B.txt" "$OUT/old_head.txt"; then
			echo "SUNQA ROW OK old save: 25 hashes over 1200 ticks, the same as on $B"
		else
			echo "SUNQA ROW FAIL old save against $B: $n lines there, $(wc -l < "$OUT/old_head.txt") here, first difference:"
			diff "$OUT/old_$B.txt" "$OUT/old_head.txt" | head -4
			bad="$bad old"
		fi
	done
	for PR in ${OLD_PAIRS:-}; do
		for B in ${PR/:/ }; do
			[ -s "$OUT/old_$B.txt" ] && continue
			git worktree add -q "/tmp/old_$B" "$B" && cp tools/qa/sunqa_old.gd "/tmp/old_$B/tools/qa/"
			"$G" --headless --path "/tmp/old_$B" --import >/dev/null 2>&1
			"$G" --headless --path "/tmp/old_$B" -s tools/qa/sunqa_old.gd > "$OUT/old_$B.log" 2>&1
			grep "^SUNOLD " "$OUT/old_$B.log" > "$OUT/old_$B.txt"
		done
		if [ "$(wc -l < "$OUT/old_${PR#*:}.txt")" = 25 ] && cmp -s "$OUT/old_${PR%:*}.txt" "$OUT/old_${PR#*:}.txt"; then
			echo "SUNQA PAIR SAME $PR"
		else
			echo "SUNQA PAIR DIFFERENT $PR: $(diff "$OUT/old_${PR%:*}.txt" "$OUT/old_${PR#*:}.txt" | grep -c '^<') of 25 lines"
		fi
	done
	[ "$(wc -l < "$OUT/old_head.txt")" = 25 ] || bad="$bad old"
	grep -q "load '' sun false weather false" "$OUT/old_head.log" || { echo "SUNQA ROW FAIL old save: did not load with both flags off"; bad="$bad old"; }
	;;
sp)
	for R in 1280x720 1920x1080; do
		timeout 1200 "$G" --path . --resolution $R --rendering-driver opengl3 -s tools/qa/sunqa.gd --no-title --seed=424242 --worldgen=2 \
			-- --out="$OUT/shots" --tag=$R > "$OUT/sp_$R.log" 2>&1
		echo "== $R exit $?"
		grep -A3 -E "SUNQA|SUNHUD error|SCRIPT ERROR|Parse Error" "$OUT/sp_$R.log" | cut -c1-420 | head -130
		grep -qE "SUNQA SUMMARY res=$R ok=[0-9]+ fail=0 errors=0" "$OUT/sp_$R.log" || bad="$bad sp$R"
	done
	;;
mp)
	PIDS=""
	for r in host:1 sam:2; do
		timeout 1800 "$G" --headless --path . -s tools/qa/sunqa_mp.gd -- --role=${r%:*} --mode=sunon --cap=1700 --out="$OUT/mp" \
			--profile=${r#*:} --mp-url=ws://127.0.0.1:41730 > "$OUT/mp_${r%:*}.log" 2>&1 &
		PIDS="$PIDS $!"
		sleep 2
	done
	wait $PIDS
	grep -h "MPQA CHECK\|MPQA FAIL\|MPQA DONE\|sunqa:" "$OUT"/mp_*.log | sort -u | cut -c1-420
	grep -h "SCRIPT ERROR\|Parse Error" -A3 "$OUT"/mp_*.log | head -20
	{ [ "$(cat "$OUT"/mp_*.log | grep -c "MPQA DONE .* fail 0")" = 2 ] && [ "$(cat "$OUT"/mp_*.log | grep -c "MPQA CHECK [a-z]* PASS sunqa: .*own tick")" = 4 ] &&
		! grep -q "SCRIPT ERROR\|MPQA CHECK [a-z]* SKIP sunqa" "$OUT"/mp_*.log; } || bad="$bad mp"
	;;
esac; done
[ -z "$bad" ] && echo "SUNQA GATE OK parts: $PARTS" || echo "SUNQA GATE BAD in:$bad"
[ -z "$bad" ]
