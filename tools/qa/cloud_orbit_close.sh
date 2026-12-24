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
# Where it dies, when it does: BT="<case> ...". Only starts with an EMPTY cache of the picture driver ever did, so every
# way empties one: "mesa" = the driver's own cache of shaders, "game" = Godot's in the user folder, "off" = the driver's is
# switched off, "soft" = emptied, and the other software driver of Mesa (softpipe, no LLVM), "keep" = nothing emptied.
if [ -n "${BT:-}" ]; then
	command -v gdb >/dev/null || sudo apt-get install -y -qq gdb >/dev/null 2>&1
	sudo sysctl -q -w kernel.core_pattern=/tmp/core.%e.%p       # under gdb itself it ends well: read what a real end leaves
	ulimit -c unlimited
	echo "CACHES $(find "$HOME" -type d \( -name 'mesa_shader_cache*' -o -name shader_cache \) 2>/dev/null | tr '\n' ' ')"
	cores=0
	for c in $BT; do
		for way in ${WAYS:-keep mesa game both off}; do
			for n in $(seq 1 ${BTS:-4}); do
				case $way in mesa|both|off|soft) rm -rf "$HOME"/.cache/mesa_shader_cache* ;; esac
				case $way in game|both) find "$HOME/.local/share" -type d -name shader_cache -prune -exec rm -rf {} + 2>/dev/null ;; esac
				rm -f /tmp/core.*
				f=shots/close/bt_${c}_${way}_$n
				extra=; [ $way = off ] && extra=MESA_SHADER_CACHE_DISABLE=true; [ $way = soft ] && extra=GALLIUM_DRIVER=softpipe
				env $extra timeout ${CLOSE_LIMIT:-240} $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/orbit_close.gd --no-title -- --case=$c > $f.txt 2>&1
				echo "BT case=$c caches=$way try=$n exit=$? $(grep -aoE 'Using Device.*' $f.txt | head -1 | cut -c1-40) $(grep -aoE 'window; .*' $f.txt | head -1)"
				core=$(ls -S /tmp/core.Godot* 2>/dev/null | head -1)     # the game's, not the one of `timeout` round it
				[ -n "$core" ] && [ $cores -lt 3 ] || continue
				cores=$((cores + 1))
				gdb -q -batch -ex "set pagination off" -ex "bt 40" -ex "info threads" -ex "thread apply all bt 12" -ex "info sharedlibrary" $G "$core" > $f.log 2>&1
				echo "CORE $(grep -aE '^Core was' $f.log | cut -c1-120)"
				grep -aE "^#|terminated" $f.log | cut -c1-220 | head -45
			done
		done
	done
fi
echo "CLOSE GATE $([ $bad = 0 ] && echo OK || echo BAD)"
exit $bad
