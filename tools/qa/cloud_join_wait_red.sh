#!/usr/bin/env bash
# Lane join-wait, cloud only: with a repair taken out its test must FAIL. One fault at a time, each on a clean tree
# (it breaks this checkout; never commit the result). Then the pictures of tools/qa/join_wait_shots.gd on this commit
# (shots/after) and on BASE_SHA (shots/before).
# Judge by "JOIN WAIT WHOLE 5 of 5 files green", "JOIN WAIT RED PROOFS red=11 of 11, script errors 0" and eight "JW DONE" lines, then look at the pictures.
# cloudtest --committed --display --fetch-depth 0 --setup "<SGL>" --artifacts "shots/**" -- "BASE_SHA=<sha> bash tools/qa/cloud_join_wait_red.sh"
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only: this breaks the tree it runs in"; exit 1; }
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
S=$PWD/shots
R=$S/red
mkdir -p "$R" "$S/after" "$S/before"
bash tools/godot_import.sh "$G" . "$R/import.log" || exit 1
# First with nothing taken out: a test that is red here proves nothing below.
for f in test_mp_drop test_net_rejoin test_net_waiting test_ui_left test_mp_quit; do
	COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$f timeout 900 "$G" --headless --path . -s tests/run_tests.gd >"$R/whole_$f.log" 2>&1
	grep -aE "^ *FAIL |^  \[" "$R/whole_$f.log" | cut -c1-260 | head -14
done
echo "JOIN WAIT WHOLE $(grep -ahE '[0-9]+ passed, 0 failed' "$R"/whole_*.log | wc -l) of 5 files green"
cat >"$R/cut.py" <<'PY'
import sys
CUTS = {
 "f2": ("net/session.gd", [("if _load_answered(p, m, ls.turn):", "if not ls.loading() and _load_answered(p, m, ls.turn):")]),
 "f4": ("net/session.gd", [("if loads.is_empty() or not load_done(int(loads[0]), m) or _num(m.u) > turn:", 'if not load_done(int(p.get("load_u", 0)), m):')]),
 "f1": ("net/session.gd", [("\t\t\t_load_told(_peers[id], turn)\n", "\t\t\t_load_told(_peers[id], turn)\n\t\t\t_load_begins(_peers[id])\n")]),
 "f3": ("net/session.gd", [('if settling(p) and int(p.get("settle_held", 0)) <= SETTLE_KICK_MS else limit', "if settling(p) else limit")]),
 "f5": ("net/session.gd", [('if why == "":   # (the admin', 'if why == "" and not (server and pid == 0):   # (the admin')]),
 "f6": ("net/session.gd", [('if role == "host" and ls.stopped == "":\n\t\t_tell_waits()', 'if role == "host" and ls.stopped == "" and not (_note != "" and Time.get_ticks_msec() < _note_until):\n\t\t_tell_waits()')]),
 "f6log": ("net/session.gd", [("the silence limit after a load", "its load has just ended"), ("the limit for holding the world up", "its load has just ended")]),
 "s7": ("ui/diplo_screen.gd", [("_held_top(k, x * k)", "_top_px(k, x * k)")]),
 "s8": ("ui/mp_confirm.gd", [("maxf(BTN_ART.y * scale, TOUCH_PX)", "BTN_ART.y * scale")]),
}
p, pairs = CUTS[sys.argv[1]]
s = open(p, encoding="utf-8", newline="").read()
for a, b in pairs:
    assert s.count(a) == 1, (p, a, s.count(a))
    s = s.replace(a, b)
open(p, "w", encoding="utf-8", newline="").write(s)
PY
red=0; all=0
proof() {   # <fault> <test file> <test>...
	local f=$1 file=$2 t; shift 2
	python3 "$R/cut.py" "$f" || { all=$((all + $#)); echo "CUT FAILED $f"; return; }
	COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$file timeout 900 "$G" --headless --path . -s tests/run_tests.gd >"$R/$f.log" 2>&1
	git checkout -q -- net ui
	echo "== $f: $(grep -aE '[0-9]+ passed' "$R/$f.log" | tail -1)"
	grep -aE "^ *FAIL |^  \[" "$R/$f.log" | cut -c1-260 | head -14
	for t in "$@"; do
		all=$((all + 1))
		if grep -qaE "^ *FAIL .*:$t " "$R/$f.log"; then red=$((red + 1)); else echo "GREEN (bad): $f $t"; fi
	done
}
proof f1 test_mp_drop test_mp_drop_join_gives_a_dead_line_no_time
proof f2 test_mp_drop test_mp_drop_loaded_before_the_host
proof f3 test_mp_drop test_mp_drop_long_wait_is_there_once
proof f4 test_mp_drop test_mp_drop_one_answer_for_each_load test_mp_drop_loaded_again_gives_no_time
proof f5 test_net_rejoin test_net_rejoin_admin_has_the_limit_too
proof f6 test_net_waiting test_net_waiting_goes_out_under_a_notice
proof f6log test_mp_drop test_mp_drop_line_dead_after_a_join
proof s7 test_ui_left scene_test_open_desk_stays_when_the_banner_or_the_storm_goes scene_test_open_desk_stays_when_a_notice_comes_or_goes
proof s8 test_mp_quit scene_test_mp_confirm_buttons_fit_a_finger
echo "JOIN WAIT RED PROOFS red=$red of $all, script errors $(cat "$R"/*.log | grep -acE 'SCRIPT ERROR|Parse Error|Error calling method')"

shoot() {   # <tree> <after|before>
	for s in 1280x720 1920x1080 393x852 320x640; do
		timeout 400 xvfb-run -a -s "-screen 0 2560x1600x24" "$G" --path "$1" --rendering-driver opengl3 --resolution $s \
			-s tools/qa/join_wait_shots.gd --no-title -- --size=$s --out="$S/$2" >"$S/$2/$s.log" 2>&1
		echo "== $2 $s exit $?"
		grep -aE -A2 "^JW|SCRIPT ERROR|Parse Error|Error calling method" "$S/$2/$s.log" | cut -c1-300 | head -20
	done
}
shoot "$PWD" after
[ -n "${BASE_SHA:-}" ] || exit 0
B=$PWD/../base_tree
git worktree add -q "$B" "$BASE_SHA" || { echo "JW base checkout failed"; exit 1; }
cp tools/qa/join_wait_shots.gd "$B/tools/qa/"
bash tools/godot_import.sh "$G" "$B" "$S/before/import.log" || exit 1
shoot "$B" before
