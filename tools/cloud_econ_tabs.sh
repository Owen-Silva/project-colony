#!/usr/bin/env bash
# Lane econland on cloud (cloudtest, Linux, xvfb + opengl3): tools/econ_tabs_shot.gd, screenshots of the Economy
# window's tabs on the sandbox town after DAYS game days (default 20). Prints every "ETS" line; exits 1 when a layer
# tab is idle, ETS END is missing or a SCRIPT ERROR was logged. Shots + log: suite_out/econ_tabs/, suite_out/ets.log.
# cloudtest --committed --timeout 40 --artifacts "suite_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip xvfb >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_econ_tabs.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
DAYS=${DAYS:-20}
SEED=${SEED:-7}
mkdir -p suite_out/econ_tabs
LOG=suite_out/ets.log
$G --headless --path . --import >suite_out/import.log 2>&1
xvfb-run -a -s "-screen 0 1280x720x24" $G --path . --rendering-driver opengl3 --resolution 1280x720 \
	-s tools/econ_tabs_shot.gd -- --seed="$SEED" --days="$DAYS" >"$LOG" 2>&1
echo "runner exit: $?"
grep -E "^ETS" "$LOG"
ERRS=$(grep -c "SCRIPT ERROR" "$LOG")
echo "script errors: $ERRS"
grep -m 5 -A2 "SCRIPT ERROR" "$LOG"
ls -la suite_out/econ_tabs
END=$(grep -E "^ETS END" "$LOG" | tail -1)
if [ -z "$END" ] || ! echo "$END" | grep -q "idle_tabs=0 " || [ "$ERRS" != "0" ]; then
	echo "ETS BAD"
	exit 1
fi
echo "ETS OK"
