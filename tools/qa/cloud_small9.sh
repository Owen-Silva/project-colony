#!/usr/bin/env bash
# Lane small-9, cloud only: every script parsed (an error ends the run), then the named tests ($1, commas) three at a time,
# then, with RED=1, one line of each repair taken out in a copy of the tree: its test must fall there.
# Judge by "S9 PARSE OK", "S9 TESTS files=N of N bad=0" and "S9 LINE PROOFS red=16 of 16".
# ROWS=11,12 runs only those proofs. Every run says its peak memory ("mem=<MB>"). A proof run has a cap on its memory
# (CAP_GB) and its time (CUT_S): one that dies by either is no proof and says so ("DIED"). test_phone_hud keeps every
# game it opens until its end, so its proofs run one at a time: three at once took the machine down (exit 143, 12-25).
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only"; exit 1; }
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
L=$PWD/shots/tests; mkdir -p "$L"
bash tools/qa/cloud_small9_parse.sh || { echo "S9 BAD parse"; exit 1; }
[ "${ALL:-1}" = 0 ] && echo "S9 every script: not checked in this run" || {
bash tools/qa/cloud_left_parse.sh all 2>&1 | tail -15 | tee "$L/parse.txt"
grep -qE "PARSE CHECK files=[0-9]+ ok=[0-9]+ bad=0" "$L/parse.txt" || { echo "S9 BAD parse"; exit 1; }
echo "S9 PARSE OK"; }
cat >"$RUNNER_TEMP/capped.py" <<'P'
# <seconds> <GB, 0 = no cap> <file for "mem=<MB> end=<code>"> <command...>
import resource, subprocess, sys
secs, gb, out = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3]
cap = (lambda: resource.setrlimit(resource.RLIMIT_AS, (gb << 30, gb << 30))) if gb else None
p = subprocess.Popen(sys.argv[4:], preexec_fn=cap)
try:
	end = p.wait(secs)
except subprocess.TimeoutExpired:
	p.kill(); p.wait(); end = "time"
open(out, "w").write("mem=%d end=%s" % (resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss >> 10, end))
P
one() { # <tree> <log> <test file> <seconds> <GB>: the whole log stays outside the artifacts, its end inside
	cd "$1" && XDG_DATA_HOME="$RUNNER_TEMP/home_$2" COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$3 python3 "$RUNNER_TEMP/capped.py" "$4" "$5" "$RUNNER_TEMP/$2.end" "$G" --headless --path . -s tests/run_tests.gd 2>&1 | head -c 20000000 >"$RUNNER_TEMP/$2.log"
	tail -c 200000 "$RUNNER_TEMP/$2.log" >"$L/$2.log"
}
test1() {
	[ -f "tests/$1.gd" ] || { echo "== $1: NO FILE"; return; }
	local t0=$SECONDS
	one "$PWD" "$1" "$1" 900 0
	local f=$RUNNER_TEMP/$1.log e
	e=$(grep -acE "SCRIPT ERROR|Parse Error|Error calling method" "$f")
	echo "== $1: $(grep -aE '[0-9]+ passed' "$f" | tail -1) errors=$e $((SECONDS - t0)) s $(cat "$RUNNER_TEMP/$1.end")
$(grep -aE '^FAIL|SCRIPT ERROR|Parse Error|Error calling method|^  \[' "$f" | cut -c1-300 | head -12)"
}
export G L; export -f one test1
echo "${1:-}" | tr ',' '\n' | grep . | xargs -r -P 3 -I{} bash -c 'test1 {}' | grep . | tee "$L/all.txt"
want=$(echo "${1:-}" | tr ',' '\n' | grep -c .)
good=$(grep -cE "^== .*[1-9][0-9]* passed, 0 failed.* errors=0 " "$L/all.txt")
echo "S9 TESTS files=$(grep -cE '^== .* passed' "$L/all.txt") of $want bad=$((want - good))"
cat "$RUNNER_TEMP"/*.log | grep -aE "^SAY small9 (time|hover|middle|long name)|^SAY small9 windows .* Build" | cut -c1-420
[ "${RED:-0}" = 1 ] || exit 0

# <file>|<sed>|<test file>|<test>: what the line did, taken out
cat >"$RUNNER_TEMP/red.txt" <<'R'
ui/colony_hud.gd|s/why.append("Status: " + status_words(c, b, st))/lines.append("Status: " + status_words(c, b, st))/|test_small9|scene_test_small9_reason_always_shows
ui/hud.gd|s/box.visible = not CARD_OFF.any(.*has(why))/box.visible = _status_off.is_empty()/|test_phone_hud|scene_test_small6_army_card_and_the_big_windows
game/me_view.gd|s/return E_SWIM if /return "" if /|test_small9|scene_test_small9_outline_knows_he_swims
ui/map_overlays.gd|s/^\t\t\te = tw$/\t\t\tpass/|test_small9|scene_test_small9_wall_tool_knows_what_refuses_it
game/lock_wait.gd|s/ or WorldLock.asks(dir))$/)/|test_small9|scene_test_small9_refused_world_keeps_drawing
game/lock_wait.gd|s/WorldLock.stop = quit/WorldLock.stop = false/|test_small9|scene_test_small9_refused_world_keeps_drawing
ui/colony_hud.gd|s/dry = no_rock_line(c, b, st)/pass/|test_small9|test_small9_worked_out_quarry_says_so
game/landing_cover.gd|s/^\t_say(false)/\tpass/|test_small9|scene_test_small9_loading_words_go_first
ui/colony_hud.gd|s/refilled below %d s/max %d s/|test_small9|test_small9_fuel_line_is_true
ui/colony_hud.gd|s/ and _hint.text == HINT_STORE:/ and false:/|test_uifix_hud|scene_test_uifix_hud_panel_keeps_minimap
ui/hud.gd|s/return c.get_child_count() == 0 or c is Container and not c is ScrollContainer/return c.get_child_count() == 0/|test_phone_hud|scene_test_small9_free_place_time
ui/inventory.gd|s/^\tNewsRoom.add(panel, mid, .side.)/\tpass/|test_phone_hud|scene_test_small6_army_card_and_the_big_windows
ui/inventory.gd|s/^\t_tip_lock.autowrap_mode = .*/\tpass/|test_small9|scene_test_small9_hover_card_of_every_tile
ui/news_room.gd|s/^\tvar past := .*/\tvar past := 0.0/|test_phone_hud|scene_test_small6_army_card_and_the_big_windows
ui/inventory.gd|s/^\tif p.x < g: .*/\tif false:/|test_small9|scene_test_small9_hover_card_in_the_middle_and_with_a_long_name
ui/hud.gd|s/^\treturn _in_sight(r)/\treturn r/|test_phone_hud|scene_test_small6_army_card_and_the_big_windows
R
proof() {
	local n=$1 f s tf x; IFS='|' read -r f s tf x < <(sed -n "${n}p" "$RUNNER_TEMP/red.txt")
	grep -qE "^PASS [a-z0-9_.]*:$x( |\$)" "$RUNNER_TEMP/$tf.log" || { echo "NO PROOF $n $f: $x does not pass on the whole tree"; return; }
	local d=$RUNNER_TEMP/tree$n
	mkdir -p "$d" && tar cf - --exclude=./.git --exclude=./shots --exclude='./Godot*' --exclude=./g.zip . | tar xf - -C "$d"
	sed -i "$s" "$d/$f"
	cmp -s "$f" "$d/$f" && { echo "NO PROOF $n $f: the line is not there"; return; }
	local t0=$SECONDS
	one "$d" "red_$n" "$tf" "${CUT_S:-400}" "${CAP_GB:-10}"
	local r=$RUNNER_TEMP/red_$n.log e; e=$(cat "$RUNNER_TEMP/red_$n.end")
	echo "ROW $n $((SECONDS - t0)) s $e, last: $(grep -aE '^(PASS|FAIL|SAY)' "$r" | tail -1 | cut -c1-200)"
	grep -qaE "[0-9]+ passed" "$r" || { echo "DIED $n $f -> $x: no summary ($e), no proof: $(grep -m2 -aiE 'memory|alloc|ERROR' "$r" | cut -c1-200)"; rm -rf "$d"; return; }
	if grep -qE "^FAIL [a-z0-9_.]*:$x( |\$)" "$r" && ! grep -qE "SCRIPT ERROR|Parse Error" "$r"; then
		echo "RED $n $f -> $x: $(grep -m1 -F ":$x]" "$r" | cut -c1-260)"
	else
		echo "GREEN $n $f -> $x $(grep -m2 -E 'SCRIPT ERROR|Parse Error' "$r")"
	fi
	rm -rf "$d"
}
export -f proof
rows=$(echo "${ROWS:-$(seq -s, "$(wc -l <"$RUNNER_TEMP/red.txt")")}" | tr ',' '\n')
heavy() { sed -n "${1}p" "$RUNNER_TEMP/red.txt" | grep -q '|test_phone_hud|'; }
: >"$L/red.txt"
for n in $rows; do heavy "$n" || echo "$n"; done | xargs -r -P 3 -I{} bash -c 'proof {}' | tee -a "$L/red.txt"
for n in $rows; do heavy "$n" && bash -c "proof $n"; done | tee -a "$L/red.txt"
echo "S9 LINE PROOFS red=$(grep -c '^RED ' "$L/red.txt") of $(echo "$rows" | grep -c .)"
