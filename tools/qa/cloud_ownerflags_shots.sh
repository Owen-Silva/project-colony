#!/usr/bin/env bash
# v0.2.1 lane ownerflags on cloud (Linux, xvfb + opengl3), one run:
#   1. tools/qa/ownerflags_shots.gd --part=city (Developed city, citizens on) and --part=off (citizens off): owner marks
#      normal / selected / Owners view at zoom 0.5 and 2, plus the Works crew tab at 1280x720 and 1920x1080 ("after")
#   2. the Works crew tab with the base ui/gov_screen.gd (OF_BASE, default 70dc3584) swapped in ("before")
#   3. tools/qa/cloud_smallfix_shots.sh: the title Continue vs the landing panel (the "gap" lines)
#   4. tools/qa/sleep_bench.gd, this tree only, the early world: sunrise_first = the first frame after the night
# Shots in shots/ (smallfix in suite_out/smallfix, sleep in shots/sleep). Judge by "OF SHOT" lines, "OF DONE" per
# part, "OF CLIP" lines, "SF OK", the SLEEPBENCH lines, and no SCRIPT ERROR.
# cloudtest --committed --display --timeout 40 --setup "<SGL>" --artifacts "shots/**" --artifacts "suite_out/smallfix/**" -- "bash tools/qa/cloud_ownerflags_shots.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=${OF_BASE:-70dc3584e91ad6c5e865a0048b7d2ba138dda7d8}
mkdir -p shots/sleep suite_out
timeout 300 $G --headless --path . --import >suite_out/import.log 2>&1
RUN=(xvfb-run -a -s "-screen 0 2560x1600x24")
for P in city off; do
	echo "=== ownerflags part $P"
	timeout 600 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1920x1080 -s tools/qa/ownerflags_shots.gd \
		-- --part=$P --out=shots >shots/of_$P.log 2>&1
	echo "exit $?"
	grep -E "^OF|SCRIPT ERROR|Parse Error|   at: " shots/of_$P.log | head -80
done
echo "=== gov crew tab, base $BASE"
cp ui/gov_screen.gd /tmp/gov_screen.gd.new
if curl -fsSL "https://raw.githubusercontent.com/Owen-Silva/project-colony/$BASE/ui/gov_screen.gd" -o ui/gov_screen.gd; then
	timeout 600 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1920x1080 -s tools/qa/ownerflags_shots.gd \
		-- --part=gov --tag=before --out=shots >shots/of_before.log 2>&1
	echo "exit $?"
	grep -E "^OF|SCRIPT ERROR|Parse Error|   at: " shots/of_before.log | head -40
else
	echo "OF base gov_screen download FAILED"
fi
cp /tmp/gov_screen.gd.new ui/gov_screen.gd
echo "=== title Continue"
bash tools/qa/cloud_smallfix_shots.sh 2>&1 | grep -E "^SF|script errors|runner exit" | head -30
echo "=== sleep, this tree"
SEED=1044246578
timeout 600 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/sleep_bench.gd \
	--no-title --seed=$SEED -- --world=early --side=new --seed=$SEED --cap=${SLEEP_CAP:-200} --shots=$PWD/shots/sleep \
	>shots/sleep.log 2>&1
echo "exit $?"
grep -E "SLEEPBENCH|SCRIPT ERROR" shots/sleep.log | head -20
ls shots shots/sleep
echo "OF ALL DONE"
