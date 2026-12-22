#!/usr/bin/env bash
# Quit-time resource leak probe (cloudtest, Linux, editor binary). Runs the smoke's "world" run
# (--headless --no-title --seed=424242 --quit-after 4000 --music-first=5) from the project folder with --verbose, so
# Godot names every resource still in use at exit ("Resource still in use: <path> (<class>)"), RUNS times.
# Prints per run: exit code, the leak count line, the named resources, and the bad lines the export smoke counts.
# cloudtest --committed --timeout 20 --artifacts "leak_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_exit_leak.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
RUNS=${RUNS:-2}
mkdir -p leak_out
bash tools/godot_import.sh "$G" . leak_out/import.log || exit 1
echo "import exit: $?"
PAT="SCRIPT ERROR|^ERROR:|USER ERROR|crash|Failed to load|Cannot open file|Resource file not found|No loader found|Parse Error"
NOISE="Unreferenced static string|leaked at exit|PagedAllocator"
LEAKS=0
for i in $(seq 1 "$RUNS"); do
	L=leak_out/world_$i.log
	S=$(date +%s)
	timeout 300 $G --headless --path . --verbose --no-title --seed=424242 --quit-after 4000 --music-first=5 >"$L" 2>&1
	E=$?
	echo "== run $i: exit=$E took $(( $(date +%s) - S )) s log_lines=$(wc -l <"$L")"
	grep -m1 "Project Colony: seed" "$L"
	grep -iE "resources still in use" "$L"
	grep -E "Resource still in use" "$L" | head -20
	echo "   smoke-counted bad lines: $(grep -iE "$PAT" "$L" | grep -vcE "$NOISE")"
	grep -iE "$PAT" "$L" | grep -vE "$NOISE" | head -10
	grep -qiE "resources still in use" "$L" && LEAKS=$((LEAKS + 1))
done
echo "leak runs: $LEAKS of $RUNS"
