#!/usr/bin/env bash
# Lane orbit-join: does the real game end cleanly when its window is closed with the orbit screen open? Exit code of every
# case, with a screen and without one. Through cloudtest with a screen; last line "CLOSE GATE OK|BAD".
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1280x720x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git log --oneline -1 2>/dev/null
bash tools/godot_import.sh "$G" . || exit 1
bad=0
mkdir -p shots/close
for how in "--rendering-driver opengl3 --resolution 1280x720" "--headless"; do
	[ -n "${NOHEAD:-}" ] && [ "$how" = --headless ] && continue
	for c in ${CASES:-none quiet fight flight}; do
		f=shots/close/${how:2:3}_$c.log
		timeout 240 $G --path . $how -s tools/qa/orbit_close.gd --no-title -- --case=$c > $f 2>&1
		e=$?
		echo "CLOSE exit=$e case=$c $how"
		grep -aE "^CLOSE|leaked|still in use|SCRIPT ERROR|Parse Error|Error calling|signal|Aborted|double free|corrupt" $f | cut -c1-200 | sort | uniq -c | head -14
		[ $e = 0 ] || bad=1
		grep -qE "NOT OPEN|SCRIPT ERROR|Parse Error|Error calling" $f && bad=1
	done
done
# where it dies, when it does: BT=<case>
if [ -n "${BT:-}" ]; then
	command -v gdb >/dev/null || sudo apt-get install -y -qq gdb >/dev/null 2>&1
	sudo sysctl -q -w kernel.core_pattern=/tmp/core.%p       # under gdb itself it ends well: read what a real end leaves
	ulimit -c unlimited
	for n in $(seq 1 ${BTS:-16}); do
		rm -f /tmp/core.*
		timeout 240 $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/orbit_close.gd --no-title -- --case=$BT > shots/close/bt_$n.txt 2>&1
		echo "BT $n exit=$?"
		tail -4 shots/close/bt_$n.txt | cut -c1-220
		core=$(ls /tmp/core.* 2>/dev/null | head -1)
		[ -n "$core" ] || continue
		gdb -q -batch -ex "set pagination off" -ex "bt 40" -ex "info registers rip" -ex "info sharedlibrary" -ex "info threads" -ex "thread apply all bt 12" $G "$core" > shots/close/bt_$n.log 2>&1
		grep -aE "^#|^Thread|^\\*|terminated" shots/close/bt_$n.log | cut -c1-200 | head -90
		break
	done
fi
echo "CLOSE GATE $([ $bad = 0 ] && echo OK || echo BAD)"
exit $bad
