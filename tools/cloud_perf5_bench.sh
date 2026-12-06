#!/usr/bin/env bash
# Lane perf5: tools/perf5_bench.gd on cloud (Linux, headless): sim tick cost per seed through the balance player.
# Env: SEEDS (1-16 | 1,4,9; default 1-16), REPS (runs per seed, default 2), MINUTES (game min per run, default 50).
# A/B: when tools/_perf5_base/ exists (uncommitted copies of main's versions of the changed files, same relative
# paths), a base tree is built next to this one (this tree + those files) and base and lane run alternately per seed
# on the same runner (ABBA order), lines tagged tag=base / tag=lane. Judge by the "P5 seed" (min over reps) lines.
# cloudtest --timeout 30 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "SEEDS=1-4 bash tools/cloud_perf5_bench.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
SEEDS=${SEEDS:-1-16}
REPS=${REPS:-2}
MIN=${MINUTES:-50}
$G --headless --path . --import >/dev/null 2>&1
SIDES="lane"
if [ -d tools/_perf5_base ]; then
	rm -rf ../p5base
	mkdir ../p5base
	tar --exclude=./Godot_v4.7.2-stable_linux.x86_64 --exclude=./g.zip -cf - . | (cd ../p5base && tar -xf -)
	(cd tools/_perf5_base && find . -type f | while read -r f; do cp "$f" "../../../p5base/$f"; echo "base file: $f"; done)
	$G --headless --path ../p5base --import >/dev/null 2>&1
	SIDES="lane base"
fi
LIST=""
for part in ${SEEDS//,/ }; do
	if [[ "$part" == *-* ]]; then
		LIST="$LIST $(seq "${part%-*}" "${part#*-}")"
	else
		LIST="$LIST $part"
	fi
done
n=0
for sd in $LIST; do
	order="$SIDES"
	if [ $((n % 2)) -eq 1 ] && [ "$SIDES" = "lane base" ]; then order="base lane"; fi
	n=$((n + 1))
	for side in $order; do
		dir=.
		[ "$side" = "base" ] && dir=../p5base
		PERF5_TAG=$side $G --headless --path "$dir" -s tools/perf5_bench.gd -- --seeds="$sd" --reps="$REPS" --minutes="$MIN" 2>&1 \
			| grep -E "^P5 (run|seed|top|memo)|SCRIPT ERROR|ERROR:" | head -60
	done
done
echo "P5 job done"
