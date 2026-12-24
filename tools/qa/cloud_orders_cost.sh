#!/usr/bin/env bash
# Lane orders-hard, item 1: cost of one costly player order (tools/qa/orders_cost.gd) on a cloud runner.
# cloudtest --committed --timeout 25 --setup "<Godot>" -- "bash tools/qa/cloud_orders_cost.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p bench_out
bash tools/godot_import.sh "$G" . bench_out/import.log || exit 1
timeout 1000 "$G" --headless --path . -s tools/qa/orders_cost.gd 2>&1 | head -c 20000000 > bench_out/orders_cost.log
grep -E "^ORDERCOST" bench_out/orders_cost.log
grep -m 5 -A3 "SCRIPT ERROR\|Parse Error" bench_out/orders_cost.log
ERRS=$(grep -c "SCRIPT ERROR\|Parse Error" bench_out/orders_cost.log)
echo "script errors: $ERRS"
grep -q "^ORDERCOST DONE" bench_out/orders_cost.log && [ "$ERRS" = "0" ]
