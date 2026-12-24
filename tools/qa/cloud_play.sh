#!/usr/bin/env bash
# QA night: one windowed playthrough (tools/qa/play_driver.gd) on cloud (cloudtest, Linux + xvfb + llvmpipe, opengl3).
# Real input from the title screen on; screenshots + play.json + play.log land in qa_out/play_s<SEED>_<DIFF>/.
# Params (env): SEED (7), DIFF (chill|peaceful|hard), MINUTES (game-minute cap, 60), REAL (real-minute cap, 50),
#               STOP (milestone id that ends the run, or none), SPEED (1-3, 2), RES (1280x720), FF (1),
#               WORLD (survival|sandbox: sandbox = Type_Sandbox on the create form, developed town, all tech),
#               TOUR (game minute of the one-time tour; -2 = after first planks (default), -1 off, 0 = at once),
#               EXTRA (more args).
# Fan out one job per seed (each its own cloudtest call, run them in parallel):
#   cloudtest --display --timeout 70 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "qa_out/**" -- "SEED=7 DIFF=chill MINUTES=150 REAL=60 bash tools/qa/cloud_play.sh"
# Proof run (first planks, seed 7): ... -- "SEED=7 STOP=first_planks MINUTES=25 REAL=20 bash tools/qa/cloud_play.sh"
# Tour proof (tour after first planks, ends after its save + reload): ... -- "SEED=7 STOP=save_reload_ok MINUTES=30 REAL=20 bash tools/qa/cloud_play.sh"
# Every tour step at once (sandbox: roads, automation rows, Trade slot unlocked): ... -- "WORLD=sandbox TOUR=0 STOP=save_reload_ok MINUTES=10 REAL=12 bash tools/qa/cloud_play.sh"
# Judge by the "PLAY END" line (reason, milestones with game minutes, anomaly count) and the ANOMALY lines.
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
SEED=${SEED:-7}
DIFF=${DIFF:-chill}
MINUTES=${MINUTES:-60}
REAL=${REAL:-50}
STOP=${STOP:-none}
SPEED=${SPEED:-2}
RES=${RES:-1280x720}
FF=${FF:-1}
WORLD=${WORLD:-survival}
TOUR=${TOUR:--2}
EXTRA=${EXTRA:-}
CIT=${CIT:-default}       # lane qa-play-1210: create form Citizens toggle (default|on|off)
SBSTART=${SBSTART:-town}  # sandbox start: town (Developed town) | empty (Empty land)
OUT="qa_out/play_s${SEED}_${DIFF}"
[ "$WORLD" != survival ] && OUT="${OUT}_${WORLD}"
[ "$CIT" != default ] && OUT="${OUT}_cit${CIT}"
[ "$SBSTART" != town ] && OUT="${OUT}_${SBSTART}"
mkdir -p "$OUT"
echo "== import"
$G --headless --path . --import >"$OUT/import.log" 2>&1
# lane play-1224: stop here when a script does not load
if grep -qE "Parse Error|SCRIPT ERROR" "$OUT/import.log"; then echo "IMPORT BAD"; grep -E -A2 "Parse Error|SCRIPT ERROR" "$OUT/import.log" | head -20; exit 1; fi
echo "== play seed=$SEED diff=$DIFF world=$WORLD tour=$TOUR minutes=$MINUTES real=$REAL stop=$STOP speed=$SPEED res=$RES ff=$FF"
# The driver caps itself at REAL minutes; the outer timeout is a backstop (+4 min).
timeout $(( (REAL + 4) * 60 )) $G --path . --rendering-driver opengl3 --resolution "$RES" -s tools/qa/play_driver.gd -- \
	--seed="$SEED" --diff="$DIFF" --minutes="$MINUTES" --real="$REAL" --stop="$STOP" --speed="$SPEED" --ff="$FF" \
	--world="$WORLD" --tour="$TOUR" --citizens="$CIT" --sbstart="$SBSTART" --out="$OUT" $EXTRA >"$OUT/godot.log" 2>&1
echo "godot exit: $?"
grep -E "^(FRAMES|PAUSE|MILESTONE|ANOMALY|TOUR|ASSIST|FF|STATE|CURSOR|ACT|EXTRA|PLAY END|V2|V3|CTL|KO)|SCRIPT ERROR|^ERROR|Parse Error" "$OUT/godot.log" | cut -c1-500 | head -320
echo "== status rows (every 5 game min)"
grep -E "^STATUS" "$OUT/godot.log" | cut -c1-420 | head -60
ERRS=$(grep -c "SCRIPT ERROR" "$OUT/godot.log")
echo "script errors: $ERRS"
grep -A3 "SCRIPT ERROR" "$OUT/godot.log" | head -30
ls "$OUT" | head -80
grep -q "^PLAY END" "$OUT/godot.log" || { echo "PLAY RESULT: no PLAY END line (driver crashed or timed out)"; exit 1; }
grep "^PLAY END" "$OUT/godot.log" | sed 's/^/PLAY RESULT: /'
