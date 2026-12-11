#!/usr/bin/env bash
# Lane v021-bankprobe (2026-12-11): runs tools/qa/probe_bank.gd (diagnose only) and prints its BANKPROBE lines.
#   ARGS default "--days=16 --fire=6"
# cloudtest --committed --timeout 45 --setup "<SH>" --artifacts "qa_out/**" -- "bash tools/qa/probe_bank.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OUT=$PWD/qa_out
mkdir -p "$OUT"
echo "tree: $(git log --oneline -1 | cut -c1-100)"
$G --headless --path . --import >"$OUT/import.log" 2>&1
$G --headless --path . -s tools/qa/probe_bank.gd -- ${ARGS:---days=16 --fire=6} >"$OUT/probe_bank.log" 2>&1
echo "exit=$?"
grep -E "^BANKPROBE" "$OUT/probe_bank.log" | grep -v "^BANKPROBE ROW" | cut -c1-1500
echo "rows: $(grep -c '^BANKPROBE ROW' "$OUT/probe_bank.log")"
grep -E "^BANKPROBE ROW" "$OUT/probe_bank.log" | head -40
echo "script errors: $(grep -c 'SCRIPT ERROR' "$OUT/probe_bank.log")"
grep -A4 "SCRIPT ERROR\|Parse Error" "$OUT/probe_bank.log" | head -30
