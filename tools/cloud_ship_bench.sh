#!/usr/bin/env bash
# Navy N2: the 40-ship worst-case tick bench (tools/qa/ship_bench.gd) on a cloud runner, with tools/army_cal.gd's
# runner-speed CAL line before and after. Prints the SHIPBENCH lines, "script errors: N" and the verdict line
# (... VERDICT ok|OVER|SEARCH). SHIPBENCH_ARGS pass through (default --reps=5 --measure=600).
# cloudtest --committed --timeout 30 --artifacts "bench_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_ship_bench.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p bench_out
$G --headless --path . --import >bench_out/import.log 2>&1
echo "SHIPBENCH CAL before $(timeout 300 $G --headless --path . -s tools/army_cal.gd 2>&1 | grep -E '^CAL' || echo 'CAL <missing>')"
timeout 900 $G --headless --path . -s tools/qa/ship_bench.gd -- ${SHIPBENCH_ARGS:---reps=5 --measure=600} >bench_out/ship_bench.log 2>&1
echo "SHIPBENCH CAL after $(timeout 300 $G --headless --path . -s tools/army_cal.gd 2>&1 | grep -E '^CAL' || echo 'CAL <missing>')"
grep -E "^SHIPBENCH" bench_out/ship_bench.log
ERRS=$(grep -c "SCRIPT ERROR\|Parse Error" bench_out/ship_bench.log)
echo "script errors: $ERRS"
grep -h -m 5 -A2 "SCRIPT ERROR\|Parse Error" bench_out/ship_bench.log
grep -q "VERDICT ok" bench_out/ship_bench.log && [ "$ERRS" = "0" ]
