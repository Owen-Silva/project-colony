#!/usr/bin/env bash
# Lane cit-perf: the phase 0 stub colony is the same game on main and on this lane. tools/cit_stub_same.gd (this tree's
# copy, run on both trees) prints a digest per game second (citizens canonical state minus the lane-only planner
# `_warm` scalar, plus the stub's agents, buildings and stock); base = a fresh clone of origin/main. Judge by
# "STUBSAME seed=S equal n/N seconds" (n = N on every seed) and the end-state diff lines (none expected).
# cloudtest --committed --timeout 30 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_cit_stub_same.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
SEEDS=${SEEDS:-1-6}
MIN=${MINUTES:-60}
OUT=$PWD/stub_same
mkdir -p "$OUT"
bash tools/godot_import.sh "$G" . || exit 1
git log --oneline -1
rm -rf ../main_src
git clone -q --depth 1 https://github.com/Owen-Silva/project-colony.git ../main_src
cp tools/cit_stub_same.gd ../main_src/tools/cit_stub_same.gd
(cd ../main_src && git log --oneline -1) && bash tools/godot_import.sh "$G" ../main_src || exit 1
for side in base lane; do
	dir=.
	[ "$side" = "base" ] && dir=../main_src
	(cd "$dir" && $G --headless --path . -s tools/cit_stub_same.gd -- --seeds="$SEEDS" --minutes="$MIN") >"$OUT/$side.log" 2>&1 &
done
wait
grep -h -E "SCRIPT ERROR" "$OUT"/*.log | head -5
python3 - "$OUT" <<'PY'
import sys, os
out = sys.argv[1]
trail, end = {}, {}
for side in ("base", "lane"):
    for line in open(os.path.join(out, side + ".log")):
        p = line.split()
        if p[:1] == ["STUBT"]:
            trail.setdefault((side, int(p[1])), []).append((int(p[2]), p[3]))
        elif p[:1] == ["STUBSAME"]:
            key = line.split(" ", 2)[1]
            body = line.split(" ", 2)[2].strip()
            if body.startswith("strip="):            # strip flag differs by design; keep the rest
                body = body.split(" ", 1)[1]
            end.setdefault((side, key), []).append(body)
seeds = sorted({k[1] for k in trail})
for s in seeds:
    b, l = trail.get(("base", s), []), trail.get(("lane", s), [])
    n = min(len(b), len(l))
    eq = sum(1 for i in range(n) if b[i] == l[i])
    first = next((b[i][0] for i in range(n) if b[i] != l[i]), None)
    print("STUBSAME seed=%d equal %d/%d seconds (base %d, lane %d)%s" % (s, eq, n, len(b), len(l),
        "" if first is None else ", first differs at second %d" % first))
for key in sorted({k[1] for k in end}):
    eb, el = end.get(("base", key), []), end.get(("lane", key), [])
    print("STUBSAME %s end lines %s (%d)" % (key, "equal" if eb == el else "DIFFER", len(eb)))
    if eb != el:
        for a, c in zip(eb, el):
            if a != c:
                print("  base: %s\n  lane: %s" % (a[:300], c[:300]))
PY
grep -h "^STUBSAME seed=1 " "$OUT/lane.log" | head -3 | cut -c1-300
echo "STUBSAME done"
