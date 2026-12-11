#!/usr/bin/env bash
# Survival HUD / notice screenshots on cloud (lane fix-hud2): tools/qa/hud2_shots.gd at 1280x720, 1366x768,
# 1920x1080 and 2560x1440 (starter / full Controls card, STORAGE FULL, stage-up card, "You are" card, join toast).
# Screenshots only. Judge by the "HUD2 SHOT" lines (7 a size = 28) and no SCRIPT ERROR.
# Lane v021-topbar: TOPBAR=1 shoots the top bar instead (hud2_shots.gd --topbar: early + late x 3 sizes x 4, jobs-on city x 3 sizes x 2 = 30 shots,
# "HUD2 TOPBAR" lines with the overlap check) and then benches the frame time (tools/qa/topbar_bench.gd) on this tree
# and on the lane's base commit (BASE, fetched by sha), lane / base / lane / base: "TOPBAR BENCH" lines.
# cloudtest --committed --display --timeout 15 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip xvfb >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "shots/*.png" -- "bash tools/qa/cloud_hud2_shots.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
timeout 300 $G --headless --path . --import >/dev/null 2>&1
RUN=()
if command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 2560x1600x24")
fi
if [ "${TOPBAR:-0}" = "1" ]; then
	timeout 900 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/hud2_shots.gd -- --no-title --topbar --out=shots > shots_godot.log 2>&1
	echo "exit $?"
	grep -E "HUD2|SCRIPT ERROR|ERROR|at: " shots_godot.log | head -120
	echo "HUD2 SHOT lines: $(grep -c 'HUD2 SHOT' shots_godot.log)"
	BASE=${BASE:-2e736226b18cd0ee615c316afd02d4eeb5faa69b}
	B=$PWD/../topbar_base
	if git fetch -q --depth=1 origin "$BASE" 2>/dev/null && git worktree add -q "$B" FETCH_HEAD 2>/dev/null; then
		cp tools/qa/topbar_bench.gd "$B/tools/qa/topbar_bench.gd"
		(cd "$B" && timeout 300 $G --headless --path . --import >/dev/null 2>&1)
	else
		echo "TOPBAR BENCH base: could not fetch $BASE (lane only)"
		B=""
	fi
	for i in 1 2; do
		timeout 120 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/topbar_bench.gd -- --no-title --tag=lane$i > bench_lane$i.log 2>&1
		grep -E "TOPBAR BENCH|SCRIPT ERROR" bench_lane$i.log | head -12
		if [ -n "$B" ]; then
			(cd "$B" && timeout 120 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/topbar_bench.gd -- --no-title --tag=base$i > "$OLDPWD/bench_base$i.log" 2>&1)
			grep -E "TOPBAR BENCH|SCRIPT ERROR" bench_base$i.log | head -12
		fi
	done
	ls shots | head -40
	exit 0
fi
timeout 600 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/hud2_shots.gd -- --no-title --seed=${SEED:-11} --out=shots > shots_godot.log 2>&1
echo "exit $?"
grep -E "HUD2|SCRIPT ERROR|ERROR|at: " shots_godot.log | head -80
echo "HUD2 SHOT lines: $(grep -c 'HUD2 SHOT' shots_godot.log)"
ls shots | head -40
