#!/usr/bin/env bash
# Planets through the world generator, on a cloud runner (headless; tools/space_worldgen_probe.gd). Parts by name:
# sheet = 12 planet maps (space_out/planets.png), land = start spots on 200+ bodies, bench = chunk time of BASE_SHA and
# this commit, alternating on the same machine (SPACEBENCH RESULT lines: neutral within 3%,
# settings within 10% on the same ground = the "land:" lines; the "mix:" lines also move when a planet has more land).
# fair = the away planets' landing rule on the same bodies (FAIR="14 old" also runs the home rule; "14" alone does not).
# Works on --os windows too.
# cloudtest --committed --fetch-depth 0 --timeout 60 --artifacts "space_out/**" -- "bash tools/qa/cloud_space_worldgen.sh sheet land bench"
set -u
mkdir -p space_out ../godot_dl
case "$(uname -s)" in
	MINGW*|MSYS*|CYGWIN*) ZIP=Godot_v4.7.2-stable_win64.exe.zip; EXE=Godot_v4.7.2-stable_win64_console.exe ;;
	*) ZIP=Godot_v4.7.2-stable_linux.x86_64.zip; EXE=Godot_v4.7.2-stable_linux.x86_64 ;;
esac
G=$(cd ../godot_dl && pwd)/$EXE
curl -sSL -o ../godot_dl/g.zip https://github.com/godotengine/godot/releases/download/4.7.2-stable/$ZIP
python3 -m zipfile -e ../godot_dl/g.zip ../godot_dl
chmod +x "$G"
BASE=${BASE_SHA:-6899f2386}
P=tools/space_worldgen_probe.gd
"$G" --headless --path . --import >space_out/import.log 2>&1
for part in "$@"; do
	case "$part" in
	sheet) "$G" --headless --path . -s $P -- sheet 2>&1 | tee space_out/sheet.log | grep -E "SPACESHEET|SCRIPT ERROR|ERROR" ;;
	land) "$G" --headless --path . -s $P -- land ${SYSTEMS:-14} >space_out/land.log 2>&1
		grep -E "NO SPOT|KIND|SUMMARY|SCRIPT ERROR" space_out/land.log | cut -c1-400 | tail -60 ;;
	fair) "$G" --headless --path . -s $P -- fair ${FAIR:-14 old} >space_out/fair.log 2>&1
		grep -E "KIND|TOTALS|SUMMARY|SCRIPT ERROR|Parse Error" space_out/fair.log | cut -c1-600 | tail -40 ;;
	bench)
		git worktree add -q ../space_base "$BASE" 2>&1 | tail -2
		cp $P ../space_base/$P
		"$G" --headless --path ../space_base --import >/dev/null 2>&1
		for i in 1 2 3 4 5 6; do
			"$G" --headless --path ../space_base -s $P -- bench 2>&1 | grep -E "SPACEBENCH|SCRIPT ERROR" | sed 's/^/base /'
			"$G" --headless --path . -s $P -- bench 2>&1 | grep -E "SPACEBENCH|SCRIPT ERROR" | sed 's/^/head /'
		done | tee space_out/bench.log
		python3 - <<'EOF'
import collections, statistics
d = collections.defaultdict(list)
for l in open("space_out/bench.log"):
    f = l.split()
    if len(f) == 4 and f[1] == "SPACEBENCH":
        d[f[0], f[2]].append(float(f[3]))
for (side, k), v in sorted(d.items()):
    if side == "head":
        b = d["base", k if ("base", k) in d else k.split(":")[0] + ":plain-six"]
        print("SPACEBENCH RESULT %s: best %.4f ms vs base %.4f = %+.1f%% | median %+.1f%%" % (k, min(v), min(b),
              100 * (min(v) / min(b) - 1), 100 * (statistics.median(v) / statistics.median(b) - 1)))
EOF
		;;
	esac
done
