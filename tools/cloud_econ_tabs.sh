#!/usr/bin/env bash
# Lane econland on cloud (cloudtest, Linux, xvfb + opengl3): tools/econ_tabs_shot.gd, screenshots of the Economy
# window's tabs on the sandbox town after DAYS game days (default 20). Prints every "ETS" line; exits 1 when a layer
# tab is idle, ETS END is missing or a SCRIPT ERROR was logged. Shots + log: suite_out/econ_tabs/, suite_out/ets.log.
# RES=1280x720,2560x1440 shoots both sizes in one run. TOAST=1: a long news toast on every tab, its rect checked
# against every button and the status line (ETS END ... toast_overlap=0).
# cloudtest --committed --timeout 40 --artifacts "suite_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip xvfb >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_econ_tabs.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
DAYS=${DAYS:-20}
SEED=${SEED:-7}
mkdir -p suite_out/econ_tabs
LOG=suite_out/ets.log
# RES: comma list of window sizes (default 1280x720). With more than one, each size's shots and log are kept in
# suite_out/econ_tabs_<size>/ and suite_out/ets_<size>.log.
RES=${RES:-1280x720}
bash tools/godot_import.sh "$G" . suite_out/import.log || exit 1
BAD=0
for R in ${RES//,/ }; do
	rm -rf suite_out/econ_tabs; mkdir -p suite_out/econ_tabs
	xvfb-run -a -s "-screen 0 ${R}x24" $G --path . --rendering-driver opengl3 --resolution "$R" \
		-s tools/econ_tabs_shot.gd -- --seed="$SEED" --days="$DAYS" --toast="${TOAST:-0}" >"$LOG" 2>&1
	echo "runner exit ($R): $?"
	grep -E "^ETS" "$LOG"
	ERRS=$(grep -c "SCRIPT ERROR" "$LOG")
	echo "script errors ($R): $ERRS"
	grep -m 5 -A2 "SCRIPT ERROR" "$LOG"
	ls -la suite_out/econ_tabs
	END=$(grep -E "^ETS END" "$LOG" | tail -1)
	if [ -z "$END" ] || ! echo "$END" | grep -q "idle_tabs=0 " || [ "$ERRS" != "0" ] \
		|| { [ "${TOAST:-0}" != "0" ] && ! echo "$END" | grep -q "toast_overlap=0"; }; then
		echo "ETS BAD ($R)"
		BAD=1
	fi
	if [ "$RES" != "1280x720" ]; then
		rm -rf "suite_out/econ_tabs_$R"; mv suite_out/econ_tabs "suite_out/econ_tabs_$R"; cp "$LOG" "suite_out/ets_$R.log"
	fi
done
[ "$BAD" = "0" ] || exit 1
echo "ETS OK"
