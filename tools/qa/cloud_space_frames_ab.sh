#!/usr/bin/env bash
# Are the frames slower than in an older commit? The flight script (tools/qa/space_flight_qa.gd) at both sizes and the
# seed 77 bench at home, three rounds on ONE machine in the order old new new old old new; then the medians side by side.
#   cloud_space_frames_ab.sh <old commit>          (git clone with that commit in it: fetches it itself)
# Prints "AB <median old> <median new> <change> <lowest-highest old> <lowest-highest new> <what>"; "SLOWER" = over 5 %.
# Judge by those lines and "FRAMES AB DONE"; a spread wider than the change proves nothing.
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OUT=$PWD/shots/ab
NEW=$PWD OLD=/tmp/old
mkdir -p "$OUT" "$OLD"
git fetch -q --depth 1 origin "$1" && git archive "$1" | tar -x -C "$OLD" || { echo "FRAMES AB BAD (no commit $1)"; exit 1; }
cp tools/qa/space_flight_qa.gd tools/qa/frame_rec.gd tools/qa/space_rig.gd "$OLD/tools/qa/"
for d in "$NEW" "$OLD"; do
	bash tools/godot_import.sh "$G" "$d" || exit 1
	timeout 300 "$G" --headless --path "$d" -s tools/qa/space_parse.gd 2>&1 | grep -aE "PARSE BAD|PARSE GATE|Parse Error"
done
n=0
for side in old new new old old new; do
	n=$((n + 1))
	d=$NEW; [ $side = old ] && d=$OLD
	for R in 1280x720 1920x1080; do
		mkdir -p /tmp/pics
		L=$OUT/$side.$n.$R.log
		(cd "$d" && timeout 1300 "$G" --path . --resolution $R --rendering-driver opengl3 -s tools/qa/space_flight_qa.gd --no-title -- --out=/tmp/pics) >"$L" 2>&1
		echo "== $side round $n $R: $(grep -a 'FLYQA summary' "$L") script errors $(grep -acE 'SCRIPT ERROR|Parse Error' "$L")"
		grep -a "FLYQA FAIL" "$L" | cut -c1-240
	done
	(cd "$d" && timeout 600 "$G" --path . --seed=77 --bench=40 --resolution 1280x720 --rendering-driver opengl3) >"$OUT/$side.$n.bench.log" 2>&1
	grep -aE "BENCH (result|colony)" "$OUT/$side.$n.bench.log" | cut -c1-300 | head -4
done
cat >/tmp/ab.py <<'P'
import glob, os, re, statistics, sys
got = {}
for f in glob.glob(sys.argv[1] + "/*.log"):
    side, _n, what = os.path.basename(f)[:-4].split(".")
    for l in open(f, encoding="utf-8", errors="replace"):
        m = re.match(r"FLYQA (?:PASS|FAIL|note) (.*)", l) if what != "bench" else re.match(r"(BENCH (?:result|colony).*)", l)
        if not m or not re.search(r"frame|\bms\b|switch|BENCH", m.group(1)):
            continue
        s = m.group(1).strip()
        s = re.sub(r"(over|under) \d+ ms", r"\1 the limit", s)
        for i, v in enumerate(re.findall(r"(?<![\w.])\d+(?:\.\d+)?", s)):
            got.setdefault((what, re.sub(r"\d+(?:\.\d+)?", "#", s)[:150], i), {}).setdefault(side, []).append(float(v))
for (what, k, i), v in sorted(got.items()):
    if len(v.get("old", [])) < 2 or len(v.get("new", [])) < 2:
        continue
    a, b = statistics.median(v["old"]), statistics.median(v["new"])
    if a == b:
        continue
    p = 100.0 * (b - a) / a if a else 0.0
    r = lambda x: "%g-%g" % (min(x), max(x))
    print("AB %8.2f %8.2f %+6.1f%% %-15s %-15s %s %s [%d]%s" % (a, b, p, r(v["old"]), r(v["new"]), what, k, i, " SLOWER" if p > 5 else ""))
P
python3 /tmp/ab.py "$OUT"
echo "FRAMES AB DONE"
