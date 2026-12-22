#!/usr/bin/env bash
# Lane v023-k: A/B frame-time bench of a busy port world (tools/transport_bench.gd: 3 harbours, 3 airports, ship,
# barge and cargo-plane lines moving) in the REAL game, base tree vs this tree, on a cloud runner (Linux + xvfb +
# llvmpipe, 1280x720, opengl3). Pattern of tools/qa/cloud_bridges.sh: BASE_SHA (default 3cca22b7) is checked out
# as a worktree at ../base_tree, the bench script is copied in, and the sides run interleaved BENCH_REPS times.
# Prints a "TBENCH <side> r<k> ..." line per run, then
#   TBENCH AB base_med_us=<median> head_med_us=<median> loss_pct=<head vs base, + = slower> limit 3% OK|OVER
# (each side's figure = median over its reps of the per-run median frame time). Logs in cloud_out/tbench/.
# cloudtest --committed --display --fetch-depth 0 --timeout 90 --artifacts "cloud_out/**" --setup "<SGL>" \
#   -- "BASE_SHA=3cca22b7 BENCH_REPS=3 bash tools/cloud_transport_bench.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
if [ ! -x "$G" ]; then
	GD=../godot_dl
	mkdir -p "$GD"
	G=$GD/Godot_v4.7.2-stable_linux.x86_64
	if [ ! -x "$G" ]; then
		curl -sSL -o "$GD/g.zip" https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip \
			|| { echo "TBENCH AB godot download failed"; exit 1; }
		if command -v unzip >/dev/null 2>&1; then unzip -q -o "$GD/g.zip" -d "$GD"; else python3 -m zipfile -e "$GD/g.zip" "$GD"; fi
		chmod +x "$G"
	fi
fi
O=cloud_out/tbench
mkdir -p $O
BASE=${BASE_SHA:-3cca22b7}
REPS=${BENCH_REPS:-3}
ARGS="--seed=${BENCH_SEED:-11} --frames=${BENCH_FRAMES:-600} --windows=${BENCH_WINDOWS:-3}"
bash tools/godot_import.sh "$G" . $O/import_head.log || exit 1
rm -rf ../base_tree
if ! git worktree add -q ../base_tree "$BASE" 2>$O/wt.err; then
	echo "TBENCH AB base checkout failed: $(head -2 $O/wt.err)"
	exit 1
fi
echo "TBENCH base $(git -C ../base_tree log --oneline -1) head $(git log --oneline -1)"
cp tools/transport_bench.gd ../base_tree/tools/
bash tools/godot_import.sh "$G" ../base_tree $O/import_base.log || exit 1
: >$O/base.med
: >$O/head.med
for rep in $(seq 1 $REPS); do
	for side in base head; do
		dir=.
		[ "$side" = "base" ] && dir=../base_tree
		log=$O/${side}_$rep.log
		timeout 600 $G --path "$dir" --resolution 1280x720 --rendering-driver opengl3 -s tools/transport_bench.gd \
			--no-title -- $ARGS >$log 2>&1
		line=$(grep -m1 -E '^TBENCH (result|FAIL)' $log || echo 'TBENCH <missing>')
		echo "TBENCH $side r$rep ${line#TBENCH }"
		echo "$line" | sed -n 's/.*med_us=\([0-9]*\).*/\1/p' >>$O/$side.med
	done
done
grep -h -E '^TBENCH (BUILD|LINE)' $O/head_1.log | head -20
grep -l -E 'SCRIPT ERROR|Parse Error' $O/*.log 2>/dev/null | head
med() { sort -n "$1" | awk '{a[NR]=$1} END {if (NR == 0) print 0; else print a[int((NR + 1) / 2)]}'; }
B=$(med $O/base.med)
H=$(med $O/head.med)
if [ "$B" -gt 0 ] && [ "$H" -gt 0 ] && [ "$(wc -l <$O/base.med)" -eq "$REPS" ] && [ "$(wc -l <$O/head.med)" -eq "$REPS" ]; then
	awk -v b=$B -v h=$H 'BEGIN { l = (h - b) * 100.0 / b; printf "TBENCH AB base_med_us=%d head_med_us=%d loss_pct=%.2f limit 3%% %s\n", b, h, l, (l <= 3.0 ? "OK" : "OVER") }'
else
	echo "TBENCH AB incomplete base_runs=$(wc -l <$O/base.med) head_runs=$(wc -l <$O/head.med) of $REPS (see $O/*.log)"
fi
git worktree remove --force ../base_tree 2>/dev/null
