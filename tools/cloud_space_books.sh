#!/usr/bin/env bash
# Lane space-books: tools/space_books_probe.gd for SB_SEEDS x SB_SIZES (default 4 seeds x 3 sizes), SB_JOBS at a time.
# Prints every SB* line, then "script errors: N" and "cases: done/asked". SB_DUMP=1 keeps the daily rows in the log.
# Windows (compare the SBH lines): cloudtest --committed --os windows --timeout 90 -- "bash tools/cloud_space_books.sh"
# cloudtest --committed --timeout 60 --setup "<godot setup>" -- "bash tools/cloud_space_books.sh"
set -u
case "$(uname -s)" in
	MINGW*|MSYS*) GODOT_BIN=${GODOT_BIN:-$PWD/Godot_v4.7.2-stable_win64_console.exe}
		[ -f "$GODOT_BIN" ] || { curl -fsSL -o g.zip https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_win64.exe.zip && python -c "import zipfile; zipfile.ZipFile('g.zip').extractall('.')"; } ;;
esac
G=${GODOT_BIN:-$PWD/Godot_v4.7.2-stable_linux.x86_64}
"$G" --headless --path . --import >/dev/null 2>&1
mkdir -p sb_out
n=0
for size in ${SB_SIZES:-first sixty late}; do
	for seed in ${SB_SEEDS:-1 2 3 4}; do
		n=$((n + 1))
		while [ "$(jobs -rp | wc -l)" -ge "${SB_JOBS:-4}" ]; do wait -n; done
		"$G" --headless --path . -s tools/space_books_probe.gd -- seed=$seed size=$size ${SB_ARGS:-} >sb_out/$size-$seed.log 2>&1 &
	done
done
wait
if [ "${SB_DUMP:-0}" = 1 ]; then grep -haE "^SB[DB] " sb_out/*.log; fi
grep -haE "^SB[RN] " sb_out/*.log
grep -haE "^SBW " sb_out/*.log
grep -haE "^SBT " sb_out/*.log
grep -haE "^SBH " sb_out/*.log | tr -d '\r'
grep -haE "SCRIPT ERROR|Parse Error|^   at:" sb_out/*.log | sort | uniq -c | head -20
echo "script errors: $(cat sb_out/*.log | grep -acE 'SCRIPT ERROR|Parse Error')"
echo "cases: $(cat sb_out/*.log | grep -ac '^SBH ')/$n"
