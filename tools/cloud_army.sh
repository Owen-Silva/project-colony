#!/usr/bin/env bash
# Army arena on cloud (cloudtest, Linux): every tactical scenario HOT + WARM, the LOD equivalence check, the hit
# table, the perf ladder (battle groups) and the one-giant-fight case. Prints every SCN/LOD/HITS/PERF line, the
# harness's final "ARENA OK|FAIL" and "script errors: N"; exits non-zero on ARENA FAIL, a missing final line or any
# SCRIPT ERROR. Full log: arena_out/arena.log. ARENA_ARGS overrides the harness arguments.
# cloudtest --timeout 30 --artifacts "arena_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_army.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p arena_out
LOG=arena_out/arena.log
bash tools/godot_import.sh "$G" . arena_out/import.log || exit 1
ARGS=${ARENA_ARGS:---scenario=all --lod=both --perf=50,200,400,1000,2000 --giant=1000,2000}
timeout 1500 $G --headless --path . -s tools/army_arena.gd -- $ARGS >"$LOG" 2>&1
echo "harness exit: $?"
grep -E "^(SCN|SWP|LOD|HITS|PERF)" "$LOG"
ERRS=$(grep -c "SCRIPT ERROR" "$LOG")
echo "script errors: $ERRS"
grep -m 10 "SCRIPT ERROR" "$LOG"
FINAL=$(grep -E "^ARENA (OK|FAIL)" "$LOG" | tail -1)
echo "final: ${FINAL:-<missing>}"
if [ "${FINAL:-}" != "ARENA OK" ] || [ "$ERRS" != "0" ]; then
	echo "ARMY BAD"
	exit 1
fi
echo "ARMY OK"
