#!/usr/bin/env bash
# v0.2.1 (lane v021-crew) on cloud (cloudtest, Linux, xvfb + opengl3): tools/title_shot.gd, the main menu's home page
# for every home design, checking the under-13 footer line. RES: comma list of sizes (default 1920x1080,1280x720);
# shots in suite_out/title_<size>/, logs suite_out/ts_<size>.log. Prints every "TS" line, "TS BAD (<size>)" on a
# missing END, an unclear line or a SCRIPT ERROR, and "TS OK" last when every size is good.
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
RES=${RES:-1920x1080,1280x720}
mkdir -p suite_out
[ -f suite_out/import.log ] || bash tools/godot_import.sh "$G" . suite_out/import.log || exit 1
BAD=0
for R in ${RES//,/ }; do
	rm -rf suite_out/title; mkdir -p suite_out/title
	LOG="suite_out/ts_$R.log"
	xvfb-run -a -s "-screen 0 ${R}x24" $G --path . --rendering-driver opengl3 --resolution "$R" \
		-s tools/title_shot.gd >"$LOG" 2>&1
	echo "runner exit ($R): $?"
	grep -E "^TS" "$LOG"
	ERRS=$(grep -c "SCRIPT ERROR" "$LOG")
	echo "script errors ($R): $ERRS"
	grep -m 5 -A2 "SCRIPT ERROR" "$LOG"
	END=$(grep -E "^TS END" "$LOG" | tail -1)
	if [ -z "$END" ] || ! echo "$END" | grep -q "unclear=0" || [ "$ERRS" != "0" ]; then
		echo "TS BAD ($R)"
		BAD=1
	fi
	rm -rf "suite_out/title_$R"; mv suite_out/title "suite_out/title_$R"
done
[ "$BAD" = "0" ] || exit 1
echo "TS OK"
