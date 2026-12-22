#!/usr/bin/env bash
# Lane dawn, same-game check (cloudtest, Linux, headless): tools/perf5_bench.gd (the balance player, MINUTES game
# minutes per run, REPS runs per seed) on SEEDS for three trees at once:
#   base = origin/main, hold = this branch with IDLE_THINKS_PER_TICK = 1 << 30 (only the exact changes: capacity
#   hold, per-kind store table, one-pass farm job), lane = this branch. Use MINUTES >= 150 for the idle budget to
#   engage (at 50 game minutes the colonies are too small: lane == base on 16/16 seeds on 380cf5a).
# Judge: "DAWN HASH hold==base n/N" (the capacity hold changes nothing), "DAWN HASH lane reps same n/N" (the idle
# budget is deterministic: every rep of a seed ends in the same state hash and quarter hashes) and the distinct count.
# cloudtest --committed --timeout 60 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_dawn_hash.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
SEEDS=${SEEDS:-1-16}
REPS=${REPS:-2}
MIN=${MINUTES:-50}
OUT=$PWD/dawn_hash
mkdir -p "$OUT"
bash tools/godot_import.sh "$G" . || exit 1
git log --oneline -1
rm -rf ../main_src ../hold_src
git clone -q --depth 1 https://github.com/Owen-Silva/project-colony.git ../main_src
(cd ../main_src && git log --oneline -1) && bash tools/godot_import.sh "$G" ../main_src || exit 1
mkdir ../hold_src
tar --exclude=./Godot_v4.7.2-stable_linux.x86_64 --exclude=./g.zip --exclude=./dawn_hash -cf - . | (cd ../hold_src && tar -xf -)
sed -i 's/^const IDLE_THINKS_PER_TICK := .*/const IDLE_THINKS_PER_TICK := 1 << 30/' ../hold_src/sim/colony.gd
grep -n "^const IDLE_THINKS_PER_TICK" sim/colony.gd ../hold_src/sim/colony.gd
for side in base hold lane; do
	dir=.
	[ "$side" = "base" ] && dir=../main_src
	[ "$side" = "hold" ] && dir=../hold_src
	(cd "$dir" && PERF5_TAG=$side $G --headless --path . -s tools/perf5_bench.gd -- --seeds="$SEEDS" --reps="$REPS" \
		--minutes="$MIN") >"$OUT/$side.log" 2>&1 &
done
wait
grep -h -E "SCRIPT ERROR" "$OUT"/*.log | head -5
grep -h -E "^P5 seed" "$OUT"/*.log
python3 - "$OUT" <<'PY'
import re, sys, os
out = sys.argv[1]
runs = {}
for side in ("base", "hold", "lane"):
    for line in open(os.path.join(out, side + ".log")):
        m = re.match(r"P5 run tag=(\w+) seed=(\d+) rep=(\d+) .*hash=(-?\d+) q=(\[.*?\])", line)
        if m:
            runs.setdefault(side, {}).setdefault(int(m.group(2)), []).append((m.group(4), m.group(5)))
seeds = sorted(runs.get("base", {}))
eq = sum(1 for s in seeds if runs["base"][s][0] == runs.get("hold", {}).get(s, [(None, None)])[0])
same = sum(1 for s in seeds if len(runs.get("lane", {}).get(s, [])) >= 2 and len(set(runs["lane"][s])) == 1)
same_b = sum(1 for s in seeds if len(set(runs["base"][s])) == 1)
diff = sum(1 for s in seeds if runs.get("lane", {}).get(s, [(None,)])[0][0] != runs["base"][s][0][0])
distinct = len(set(runs.get("lane", {}).get(s, [("?",)])[0][0] for s in seeds))
print("DAWN HASH hold==base (hash and quarter hashes) %d/%d" % (eq, len(seeds)))
print("DAWN HASH lane reps same %d/%d (base reps same %d/%d); lane differs from base on %d/%d seeds; %d distinct lane hashes" % (
    same, len(seeds), same_b, len(seeds), diff, len(seeds), distinct))
PY
echo "DAWN HASH done"
