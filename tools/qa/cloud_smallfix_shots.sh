#!/usr/bin/env bash
# Lane v021-smallfix (G7) on cloud (Linux, xvfb + opengl3): tools/qa/smallfix_shots.gd, landing_day home with Continue
# before/after the fix at 4 sizes; shots in suite_out/smallfix/, log suite_out/sf.log. Prints every "SF" line and
# "SF OK" last when the END line shows after_bad=0 and no SCRIPT ERROR.
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p suite_out
[ -f suite_out/import.log ] || bash tools/godot_import.sh "$G" . suite_out/import.log || exit 1
LOG=suite_out/sf.log
xvfb-run -a -s "-screen 0 2560x1600x24" $G --path . --rendering-driver opengl3 --resolution 1280x720 \
	-s tools/qa/smallfix_shots.gd >"$LOG" 2>&1
echo "runner exit: $?"
grep -E "^SF" "$LOG"
ERRS=$(grep -c "SCRIPT ERROR" "$LOG")
echo "script errors: $ERRS"
grep -m 5 -A2 "SCRIPT ERROR" "$LOG"
END=$(grep -E "^SF END" "$LOG" | tail -1)
if [ -z "$END" ] || ! echo "$END" | grep -q "after_bad=0" || [ "$ERRS" != "0" ]; then
	echo "SF BAD"
	tail -20 "$LOG"
	exit 1
fi
echo "SF OK"
