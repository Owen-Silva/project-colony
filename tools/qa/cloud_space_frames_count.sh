#!/usr/bin/env bash
# Is a slow part of the flight really more work, or a slow machine? The parts that looked slower in
# cloud_space_frames_ab.sh, plus the quiet town at 1280x720 as control, with what was DRAWN per frame beside the times.
#   cloud_space_frames_count.sh <old commit>
# One round per tree is thrown away (it fills the shader cache), then old new new old old new, size by size.
# Per part: the middle frame of each round, then objects, draw calls, primitives and every script's _draw calls per frame.
# Judge by "FRAMES COUNT DONE" and the lines before it; SAME / MORE / LESS = all three new rounds against all three old.
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OUT=$PWD/shots/count
NEW=$PWD OLD=/tmp/old
mkdir -p "$OUT" "$OLD" /tmp/pics
git fetch -q --depth 1 origin "$1" && git archive "$1" | tar -x -C "$OLD" || { echo "FRAMES COUNT BAD (no commit $1)"; exit 1; }
cp tools/qa/space_flight_qa.gd tools/qa/frame_rec.gd tools/qa/space_rig.gd "$OLD/tools/qa/"
for d in "$NEW" "$OLD"; do
	bash tools/godot_import.sh "$G" "$d" || exit 1
	timeout 300 "$G" --headless --path "$d" -s tools/qa/space_parse.gd >/tmp/parse.log 2>&1
	grep -aE "PARSE BAD|PARSE GATE|Parse Error" /tmp/parse.log
	grep -q "PARSE GATE OK" /tmp/parse.log || { echo "FRAMES COUNT BAD (a script does not load)"; exit 1; }
done
for R in 1280x720 1920x1080; do
	STOP="night landing"; [ $R = 1920x1080 ] && STOP="landing picker opening"
	n=-2
	for side in old new old new new old old new; do
		n=$((n + 1))
		d=$NEW; [ $side = old ] && d=$OLD
		L=$OUT/$side.$n.$R.log; [ $n -le 0 ] && L=$OUT/away.$side.$R.log
		(cd "$d" && FLY_COUNT=1 FLY_STOP="$STOP" timeout 900 "$G" --path . --resolution $R --rendering-driver opengl3 -s tools/qa/space_flight_qa.gd --no-title -- --out=/tmp/pics) >"$L" 2>&1
		echo "== $(basename "$L" .log): $(grep -a 'FLYQA summary' "$L" | head -1) counts $(grep -ac '^FLYCOUNT' "$L") script errors $(grep -acE 'SCRIPT ERROR|Parse Error' "$L")"
		grep -a "FLYQA FAIL" "$L" | cut -c1-240
		if [ $n -le 0 ] && ! grep -aE '^FLYCOUNT.*"info":\[' "$L" | grep -qvE '"info":\[(0(\.0)?,?)+\]'; then
			grep -aE "SCRIPT ERROR|FLYCOUNT" -A2 "$L" | head -12 | cut -c1-300
			echo "FRAMES COUNT BAD (nothing was counted)"; exit 1
		fi
	done
done
cat >/tmp/count.py <<'P'
import glob, json, os, statistics, sys
got = {}
for f in glob.glob(sys.argv[1] + "/*.log"):
    side, n, size = os.path.basename(f)[:-4].split(".")
    if side == "away":
        continue
    for l in open(f, encoding="utf-8", errors="replace"):
        if l.startswith("FLYCOUNT "):
            d = json.loads(l[9:])
            got.setdefault((size, d["what"]), {}).setdefault(side, []).append((int(n), d))
NAMES = ["objects", "draw calls", "primitives", "canvas objects", "canvas draw calls", "canvas primitives"]
def word(a, b):
    return "MORE" if min(b) > max(a) else "LESS" if max(b) < min(a) else "SAME"
for (size, what), v in sorted(got.items()):
    if len(v.get("old", [])) < 3 or len(v.get("new", [])) < 3:
        print("PART %s %s: rounds missing %s" % (size, what, {k: len(x) for k, x in v.items()}))
        continue
    a, b = ([d for _n, d in sorted(v[k], key=lambda x: x[0])] for k in ("old", "new"))
    ta, tb = [d["mid"] for d in a], [d["mid"] for d in b]
    over = "overlap" if min(tb) <= max(ta) and min(ta) <= max(tb) else "NO OVERLAP"
    print("PART %s %s: middle frame old %s new %s, %+.1f %%, %s" % (size, what, ["%.1f" % x for x in ta], ["%.1f" % x for x in tb],
        100.0 * (statistics.median(tb) / statistics.median(ta) - 1), over))
    for i, name in enumerate(NAMES):
        x, y = [d["count"]["info"][i] for d in a], [d["count"]["info"][i] for d in b]
        print("  %-4s %-18s old %s new %s" % (word(x, y), name, x, y))
    for who in sorted(set(w for d in a + b for w in d["count"]["draws"])):
        x, y = [d["count"]["draws"].get(who, 0) for d in a], [d["count"]["draws"].get(who, 0) for d in b]
        if word(x, y) != "SAME" or max(x + y) >= 0.5:
            print("  %-4s _draw per frame %-28s old %s new %s" % (word(x, y), who, x, y))
P
python3 /tmp/count.py "$OUT"
echo "FRAMES COUNT DONE"
