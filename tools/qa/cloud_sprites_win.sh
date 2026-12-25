#!/usr/bin/env bash
# Lane sprite-spikes: the same pieces as tools/qa/cloud_sprites_probe.sh on a Windows runner (Owen's laptop is Windows),
# in a real window: the town, and the town while busy loops fight for the cores. Windows gives no thread CPU time (cpu=-1).
#   SP_SECS (22)  SP_REPS (2)
# cloudtest --committed --os windows --timeout 40 -- "bash tools/qa/cloud_sprites_win.sh"
set -u
mkdir -p gd shots/sprites
curl -sSL -o gd/g.zip https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_win64.exe.zip || { echo "SPRITES GATE BAD download"; exit 1; }
7z x -y -ogd gd/g.zip >/dev/null
G=gd/Godot_v4.7.2-stable_win64_console.exe
bash tools/godot_import.sh "$G" . import.log || { echo "SPRITES GATE BAD import"; exit 1; }
if grep -aE "Parse Error|SCRIPT ERROR" import.log; then echo "SPRITES GATE BAD parse"; exit 1; fi
bad=0
for r in $(seq 1 "${SP_REPS:-2}"); do
	for S in town town-load; do
		L=shots/sprites/win-$S-$r.log
		LOADS=()
		if [ $S = town-load ]; then
			# Native processes above normal priority: Git Bash loops did not slow the game at all.
			# Judge the load by wall= and by flush_render_swap, never by the frame count: the bench adds up frame deltas,
			# which stop at 150 ms, so slow frames count the same with and without load.
			for i in $(seq 1 $(( $(nproc) * 2 ))); do
				python -c "import ctypes, time
k = ctypes.windll.kernel32
k.GetCurrentProcess.restype = ctypes.c_void_p
k.SetPriorityClass.argtypes = [ctypes.c_void_p, ctypes.c_uint]
if not k.SetPriorityClass(k.GetCurrentProcess(), 0x8000): print('LOAD priority not set')
e = time.time() + 230
while time.time() < e:
    f = time.time() + 0.02 + 0.03 * (hash(str(e)) % 3)
    while time.time() < f: pass
    time.sleep(0.02)" & LOADS+=($!)
			done
		fi
		T0=$SECONDS
		timeout -k 20 240 "$G" --path . --rendering-method gl_compatibility --resolution 1280x720 -- --bench="${SP_SECS:-22}" --seed=77 \
			--worldgen=2 --update-url=http://127.0.0.1:9/none --bench-downtown=60 --bench-local=day --bench-sky=clear --bench-sprites >$L 2>&1
		WALL=$((SECONDS - T0))
		[ ${#LOADS[@]} -gt 0 ] && { kill "${LOADS[@]}"; wait "${LOADS[@]}" 2>/dev/null; }
		echo "== $S win run $r loads=${#LOADS[@]} cores=$(nproc) wall=${WALL}s"
		grep -aE "^SPRITES|^BENCH (start|result|prof)|^OpenGL|SCRIPT ERROR|Parse Error|Error calling" $L | cut -c1-420
		grep -aqE "SCRIPT ERROR|Parse Error|Error calling method" $L && bad=1
		grep -aqE "^SPRITES frames=[1-9]" $L || { echo "no SPRITES lines"; tail -15 $L; bad=1; }
	done
done
echo "SPRITES GATE $([ $bad = 0 ] && echo OK || echo BAD)"
