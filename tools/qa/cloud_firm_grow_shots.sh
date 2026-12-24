#!/usr/bin/env bash
# Lane firm-grow, cloud (Linux + xvfb + llvmpipe): tools/qa/firm_grow_shots.gd at 1280x720 and 1920x1080, shots into
# shots/. Judge by the "OWNERQA SUMMARY" line of each size, then look at the pictures.
# cloudtest --committed --display --timeout 60 --artifacts "shots/**" --setup "<SGL>" -- "bash tools/qa/cloud_firm_grow_shots.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/godot_import.sh "$G" . || exit 1
mkdir -p shots
for R in ${OWNER_RES:-1280x720 1920x1080}; do
	echo "== $R"
	timeout 1500 xvfb-run -a -s "-screen 0 2560x1600x24" "$G" --path . --resolution $R --rendering-driver opengl3 \
		-s tools/qa/firm_grow_shots.gd --no-title -- --out=shots --tag=$R > shots/owner_$R.log 2>&1
	echo "exit $?"
	grep -aE "OWNERQA|SCRIPT ERROR|Parse Error" shots/owner_$R.log | cut -c1-500 | head -120
done
echo "OWNERQA DONE"
