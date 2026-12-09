#!/usr/bin/env bash
# Lane lockstep (integration): single-player tick A/B + same-game hash check, one cloud run (cloudtest, Linux,
# headless). Sides, all on the same runner, in parallel per seed:
#   lane = this commit (multiplayer merged in, hidden behind --mp; run WITHOUT --mp, as a player would);
#   base = origin/main;
#   sort = origin/main + only the army ws.sort() determinism fix (sim/army/army.gd _clear_attackers).
# lane == sort on every seed proves the merge changes nothing in a single-player game except that fix;
# lane vs base differs only on seeds where a fight ran the changed path.
# Each side runs this branch's tools/qa/soak.gd --mode=sim for SEEDS x DAYS and prints
# "LOCKSTEP SP AB side=.. seed=.. tick_mean_ms=.. tick_worst_ms=.. hash=..".
# cloudtest --committed --timeout 60 --artifacts "ab_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_lockstep_sp_ab.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
SEEDS=${SEEDS:-1,2,3,4}
DAYS=${DAYS:-10}
OUT=$PWD/ab_out
mkdir -p "$OUT"
nproc
$G --headless --path . --import >/dev/null 2>&1
git log --oneline -1
for side in base sort; do
	rm -rf "../${side}_src"
	git clone -q --depth 1 https://github.com/Owen-Silva/project-colony.git "../${side}_src"
	git -C "../${side}_src" log --oneline -1 | sed "s/^/$side: /"
	cp tools/qa/soak.gd "../${side}_src/tools/qa/soak.gd"
done
# sort side: insert the one line before _clear_attackers' "var wd := _wide" (the only such line in army.gd)
sed -i 's/^\tvar wd := _wide$/\tws.sort()\n\tvar wd := _wide/' ../sort_src/sim/army/army.gd
echo "sort side army.gd diff vs base:"; diff ../base_src/sim/army/army.gd ../sort_src/sim/army/army.gd
for side in base sort; do
	(cd "../${side}_src" && $G --headless --path . --import >/dev/null 2>&1)
done
run_side() {
	local side=$1 sd=$2 dir=.
	[ "$side" != "lane" ] && dir=../${side}_src
	mkdir -p "$OUT/$side"
	(cd "$dir" && $G --headless --path . -s tools/qa/soak.gd -- --mode=sim --seed="$sd" --days="$DAYS" --prof=1 \
		--real=80 --out="$OUT/$side") >"$OUT/$side/s${sd}.log" 2>&1
}
for sd in ${SEEDS//,/ }; do
	pids=""
	for side in lane base sort; do
		run_side "$side" "$sd" &
		pids="$pids $!"
	done
	wait $pids
	for side in lane base sort; do
		grep -E "SCRIPT ERROR|SOAK stop" "$OUT/$side/s${sd}.log" | head -5
		python3 - "$OUT/$side/s${sd}_sim.json" "$side" "$sd" <<'PY'
import json, sys
p, side, sd = sys.argv[1], sys.argv[2], sys.argv[3]
try:
    j = json.load(open(p))
except Exception as e:
    print("LOCKSTEP SP AB side=%s seed=%s json missing: %s" % (side, sd, e)); sys.exit(0)
s = j["summary"]; st = s.get("slow_ticks", {})
print("LOCKSTEP SP AB side=%s seed=%s days=%s pop=%s tick_mean_ms=%s tick_worst_ms=%s over10=%s hash=%s script_errors=%s" % (
    side, sd, s.get("days"), s.get("pop"), s.get("tick_ms_mean"), s.get("tick_ms_worst"), st.get("over10"), s.get("hash"),
    s.get("script_errors")))
PY
	done
done
echo "LOCKSTEP SP AB done"
