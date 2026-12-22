#!/usr/bin/env bash
# Lane econland on cloud (cloudtest, Linux): tools/econ_sandbox_run.gd on the sandbox Developed town (invariants
# checked every econ hour), DAYS game days (default 48), seed SEED (default 7). Prints every "ESB" line; exits 1
# when the run has no ESB END line, any invariant failed, or a SCRIPT ERROR was logged. Log: suite_out/esb.log.
# cloudtest --committed --timeout 40 --artifacts "suite_out/**" --setup "<the setup in tools/cloud_suite.sh>" -- "bash tools/cloud_econ_sandbox.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
DAYS=${DAYS:-48}
SEED=${SEED:-7}
mkdir -p suite_out
LOG=suite_out/esb.log
bash tools/godot_import.sh "$G" . suite_out/import.log || exit 1
$G --headless --path . -s tools/econ_sandbox_run.gd -- --seed="$SEED" --days="$DAYS" >"$LOG" 2>&1
echo "runner exit: $?"
grep -E "^ESB" "$LOG"
ERRS=$(grep -c "SCRIPT ERROR" "$LOG")
echo "script errors: $ERRS"
grep -m 5 -A2 "SCRIPT ERROR" "$LOG"
END=$(grep -E "^ESB END" "$LOG" | tail -1)
if [ -z "$END" ] || ! echo "$END" | grep -q "inv_fail=0$" || [ "$ERRS" != "0" ]; then
	echo "ESB BAD"
	exit 1
fi
echo "ESB OK"
