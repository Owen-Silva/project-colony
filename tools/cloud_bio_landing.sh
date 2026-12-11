#!/usr/bin/env bash
# Lane bio-landing: tools/bio_landing_probe.gd (gen 2 landings, the nearest land tile of every other biome of the
# set from each home, landing time); headless, Linux. Env BL_SEEDS / BL_MP / BL_MAX pass through.
# cloudtest --committed --timeout 60 -- "bash tools/cloud_bio_landing.sh"
# Then (BL_EXTRA=0 skips) the BIO-WIDE perf tools (tools/biomes_gencost.gd "BIOGEN", tools/biomes_gen2.gd "GEN2") and
# the test files matching BL_TESTS (default test_biomes_) through tests/run_tests.gd.
# Judge by "BIOLAND SUMMARY", "BIOGEN WIDE", "GEN2 cost" and the runner's "N passed, M failed".
set -u
unset COLONY_WORLDGEN
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
GD=../godot_dl
mkdir -p "$GD"
ZIP=Godot_v4.7.2-stable_linux.x86_64.zip
G=$GD/Godot_v4.7.2-stable_linux.x86_64
if [ ! -x "$G" ]; then
	curl -sSL -o "$GD/g.zip" "$REL/$ZIP" || { echo "godot download failed"; exit 1; }
	unzip -q -o "$GD/g.zip" -d "$GD" || python3 -m zipfile -e "$GD/g.zip" "$GD"
	chmod +x "$G"
fi
git log --oneline -1 2>/dev/null
"$G" --headless --path . --import >/dev/null 2>&1
"$G" --headless --path . -s tools/bio_landing_probe.gd 2>&1 | grep -E "BIOLAND|SCRIPT ERROR|ERROR|Error"
[ "${BL_EXTRA:-1}" = "0" ] && exit 0
"$G" --headless --path . -s tools/biomes_gencost.gd 2>&1 | grep -E "BIOGEN|SCRIPT ERROR|ERROR|Error"
"$G" --headless --path . -s tools/biomes_gen2.gd 2>&1 | grep -E "GEN2|BIOGEN|SCRIPT ERROR|ERROR|Error"
for only in $(echo "${BL_TESTS:-test_biomes_}" | tr ',' ' '); do   # comma-separated filters, one runner each
	echo "tests: $only"
	COLONY_TEST_LOCK=0 COLONY_TEST_ONLY="$only" timeout --signal=KILL 12m "$G" --headless --path . -s tests/run_tests.gd 2>&1 \
		| grep -E "FAIL|passed|failed|BIOCORE|BIOGEN old|BIOGEN landing|SCRIPT ERROR|Parse Error"
done
