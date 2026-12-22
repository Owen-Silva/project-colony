#!/usr/bin/env bash
# MP-VIEW gate (lane mp-view-d), one cloud job (cloudtest, Linux + xvfb + llvmpipe: SOFTWARE GL, so FPS is
# relative only: compare base vs tree from the same run, never across runs). Everything lands in mpv_out/:
#   1. FPS: game/bench.gd (--bench, same seed, same seconds) at N=1 on BASE (default 8f8a24ab, the mp-view base;
#      fetched at depth 1 into a worktree if the checkout lacks it) vs this TREE, interleaved base/tree REPS times
#      (median avg_fps), then N=2, 4, 6 colonies on the tree (--mp-players=N; bench.gd adds the colonies itself
#      when main.gd has no hook, so this half needs no other lane), MP_REPS each.
#   2. Shots, N=1: tools/game_shots.gd (--game-shots) on base and on the tree, plus the tree once more as the
#      noise floor; per scene "identical" / "DIFF" (base != tree while tree == tree again) / "noisy" (the tree
#      differs from itself: timing-dependent, not judged; "noisy SUSPECT" when base~tree > 3x that noise + 0.05,
#      listed for a look, not judged), by Image.compute_image_metrics (mean channel error, 0..255). game_shots is
#      timing-dependent under llvmpipe (first run: all 21 scenes noisy), so the N=1 pixel check is a look-list.
#   3. Shots, N=2: tools/mp_view_shots.gd (--mp-players=2 --me=K --mp-shots=DIR) for me=0 and me=1. Needs lane M's
#      main.gd flags (--mp-shots / --mp-players / --me); without them this part prints SKIP and is not judged.
# Last line: "MPVIEW SUMMARY ... VERDICT ok|BAD" (BAD: a script error, a missing bench line, N=1 tree FPS below
# base by more than FPS_TOL %, a pixel DIFF at N=1, or a missing MP shot; exits non-zero).
# cloudtest --committed --display --timeout 45 --artifacts "mpv_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_mp_view.sh"
# Env (or $1 = base sha): BASE=8f8a24ab0ac9f19b8eb055b9f4576cd1fb156d97 SEED=77 SECS=30 REPS=3 MP_REPS=2 NS="2 4 6"
#   FPS_TOL=5 SHOT_SEED=11 SHOTS=1 (0 = FPS only) BENCH=1 (0 = shots only)
set -u
G=$(pwd)/Godot_v4.7.2-stable_linux.x86_64
BASE=${1:-${BASE:-8f8a24ab0ac9f19b8eb055b9f4576cd1fb156d97}}
SEED=${SEED:-77}; SECS=${SECS:-30}; REPS=${REPS:-3}; MP_REPS=${MP_REPS:-2}; NS=${NS:-2 4 6}
FPS_TOL=${FPS_TOL:-5}; SHOT_SEED=${SHOT_SEED:-11}
OUT=$(pwd)/mpv_out
BT=$(cd .. && pwd)/mpv_base
mkdir -p "$OUT/logs"
BAD=""
bad() { BAD="$BAD $1"; }

# --- base tree -------------------------------------------------------------------------------------------------
if ! git cat-file -e "$BASE^{commit}" 2>/dev/null; then
	git fetch -q --depth=1 origin "$BASE" 2>"$OUT/logs/fetch.err" || { echo "MPVIEW base fetch of $BASE failed: $(head -2 "$OUT/logs/fetch.err")"; }
fi
rm -rf "$BT"; git worktree prune 2>/dev/null
if git worktree add -q --detach "$BT" "$BASE" 2>"$OUT/logs/wt.err"; then
	echo "MPVIEW base $(git -C "$BT" log --oneline -1 | cut -c1-70)"
else
	echo "MPVIEW base checkout failed: $(head -2 "$OUT/logs/wt.err")"; bad base_checkout; BT=""
fi
echo "MPVIEW tree $(git log --oneline -1 | cut -c1-70)"
bash tools/godot_import.sh "$G" . "$OUT/logs/import_tree.log" || exit 1
if [ -n "$BT" ]; then bash tools/godot_import.sh "$G" "$BT" "$OUT/logs/import_base.log" || exit 1; fi

# One bench run: $1 = dir, $2 = log name, rest = extra args. Prints the avg_fps (or "").
bench() {
	local dir=$1 lg="$OUT/logs/$2.log"; shift 2
	timeout $((SECS * 4 + 120)) $G --path "$dir" --seed=$SEED --bench=$SECS --resolution 1280x720 \
		--rendering-driver opengl3 "$@" >"$lg" 2>&1
	grep -m1 "^BENCH result" "$lg" | sed -nE 's/.* avg_fps=([0-9.]+).*/\1/p'
}
median() { tr ' ' '\n' | grep -v '^$' | sort -g | awk '{a[NR]=$1} END {if (NR == 0) print ""; else if (NR % 2) print a[(NR+1)/2]; else printf "%.1f\n", (a[NR/2]+a[NR/2+1])/2}'; }

FPS_LINE="fps skipped"
if [ "${BENCH:-1}" != "0" ]; then
	# --- 1a. N=1 base vs tree, interleaved ---
	FB=""; FT=""
	for r in $(seq 1 "$REPS"); do
		if [ -n "$BT" ]; then
			b=$(bench "$BT" "bench_n1_base_r$r"); echo "MPVIEW fps n1 base r$r: ${b:-<missing>}"
			[ -z "$b" ] && bad "bench_n1_base_r$r"; FB="$FB $b"
		fi
		t=$(bench . "bench_n1_tree_r$r"); echo "MPVIEW fps n1 tree r$r: ${t:-<missing>}"
		[ -z "$t" ] && bad "bench_n1_tree_r$r"; FT="$FT $t"
	done
	MB=$(echo "$FB" | median); MT=$(echo "$FT" | median)
	DELTA="n/a"
	if [ -n "$MB" ] && [ -n "$MT" ]; then
		DELTA=$(awk -v b="$MB" -v t="$MT" 'BEGIN {printf "%+.1f%%", (t - b) / b * 100}')
		awk -v b="$MB" -v t="$MT" -v tol="$FPS_TOL" 'BEGIN {exit !(t < b * (1 - tol / 100))}' && bad "n1_fps_slower"
	fi
	FPS_LINE="n1 base=${MB:-?} tree=${MT:-?} ($DELTA)"
	# --- 1b. N colonies on the tree ---
	for n in $NS; do
		FN=""
		for r in $(seq 1 "$MP_REPS"); do
			f=$(bench . "bench_n${n}_tree_r$r" --mp-players=$n)
			got=$(grep -m1 "^BENCH mp:" "$OUT/logs/bench_n${n}_tree_r$r.log" | sed -nE 's/.*players=([0-9]+).*/\1/p')
			echo "MPVIEW fps n$n tree r$r: ${f:-<missing>} (players=${got:-?})"
			[ -z "$f" ] && bad "bench_n${n}_r$r"
			[ "${got:-0}" != "$n" ] && bad "n${n}_players=${got:-?}"
			FN="$FN $f"
		done
		FPS_LINE="$FPS_LINE n$n=$(echo "$FN" | median)"
	done
	grep -h "^BENCH 1B\|^BENCH mp" "$OUT"/logs/bench_*.log | sort | uniq -c | head -20
fi

# --- 2. N=1 shots: base vs tree (+ tree again = noise floor) ------------------------------------------------------
PIX_LINE="pix skipped"
MPS_LINE="mp shots skipped"
if [ "${SHOTS:-1}" != "0" ]; then
	shots() {   # $1 = dir, $2 = out subdir
		timeout 400 $G --path "$1" --seed=$SHOT_SEED --no-title --rendering-driver opengl3 --resolution 1920x1080 \
			--game-shots="$OUT/$2" >"$OUT/logs/$2.log" 2>&1
		echo "MPVIEW shots $2: $(ls "$OUT/$2" 2>/dev/null | grep -c png) png"
	}
	[ -n "$BT" ] && shots "$BT" n1_base
	shots . n1_tree
	shots . n1_tree2
	# Pixel metrics with Godot itself (C++ compute_image_metrics; no PIL on the runner). Generated, never committed.
	cat >mpv_pixdiff.gd <<'EOF'
extends SceneTree
## args: <dirA> <dirB> <dirC>: for every png in B, metrics A vs B and B vs C ("max" 0 = identical).
func _init() -> void:
	var a: PackedStringArray = OS.get_cmdline_user_args()
	var same := 0
	var diff := 0
	var noisy := 0
	var suspect := 0
	var names := DirAccess.get_files_at(a[1])
	for f in names:
		if not f.ends_with(".png"):
			continue
		var ib := Image.load_from_file(a[1].path_join(f))
		var r := []
		for d in [a[0], a[2]]:
			var p: String = d.path_join(f)
			var io := Image.load_from_file(p) if FileAccess.file_exists(p) else null
			if io == null or io.get_size() != ib.get_size():
				r.append(-1.0)
				continue
			if io.get_data() == ib.get_data():
				r.append(0.0)
				continue
			r.append(float(ib.compute_image_metrics(io, false)["mean"]))
		var tag := "identical"
		if r[1] != 0.0 and r[0] > 3.0 * r[1] + 0.05:
			tag = "noisy SUSPECT"   # base~tree well above the tree's own noise: look at this pair
			noisy += 1
			suspect += 1
		elif r[1] != 0.0:
			tag = "noisy"
			noisy += 1
		elif r[0] != 0.0:
			tag = "DIFF"
			diff += 1
		else:
			same += 1
		print("MPVIEW pix %-28s base~tree mean=%.4f tree~tree2 mean=%.4f %s" % [f, r[0], r[1], tag])
	print("MPVIEW pix total: identical=%d diff=%d noisy=%d suspect=%d" % [same, diff, noisy, suspect])
	quit()
EOF
	if [ -n "$BT" ]; then
		$G --headless --path . -s res://mpv_pixdiff.gd -- "$OUT/n1_base" "$OUT/n1_tree" "$OUT/n1_tree2" >"$OUT/logs/pixdiff.log" 2>&1
		grep "^MPVIEW pix" "$OUT/logs/pixdiff.log"
		T=$(grep -m1 "^MPVIEW pix total" "$OUT/logs/pixdiff.log")
		if [ -z "$T" ]; then bad pixdiff_missing; PIX_LINE="pix <missing>"; else
			PIX_LINE="pix n1 ${T#MPVIEW pix total: }"
			echo "$T" | grep -q "diff=0 " || bad n1_pixel_diff
		fi
	fi
	rm -f mpv_pixdiff.gd mpv_pixdiff.gd.uid
	rm -rf "$OUT/n1_tree2"
	# --- 3. N=2 shots from each side ---
	if grep -q '"mp-shots"' game/main.gd; then
		MPS_LINE="mp shots"
		for k in 0 1; do
			timeout 400 $G --path . --seed=$SHOT_SEED --no-title --rendering-driver opengl3 --resolution 1920x1080 \
				--mp-players=2 --me=$k --mp-shots="$OUT/mp2" >"$OUT/logs/mp2_me$k.log" 2>&1
			grep -E "^MPVIEW SHOTS" "$OUT/logs/mp2_me$k.log" | head -3
			c=$(ls "$OUT/mp2" 2>/dev/null | grep -c "^mp_me${k}_.*png")
			MPS_LINE="$MPS_LINE me$k=$c/5"
			[ "$c" != "5" ] && bad "mp_shots_me$k=$c"
		done
	else
		MPS_LINE="mp shots SKIP (main.gd has no --mp-shots: lane M not merged)"
		echo "MPVIEW $MPS_LINE"
	fi
fi

ERRS=$(cat "$OUT"/logs/*.log 2>/dev/null | grep -c "SCRIPT ERROR")
cat "$OUT"/logs/*.log 2>/dev/null | grep -m 5 -A2 "SCRIPT ERROR"
[ "$ERRS" != "0" ] && bad "script_errors=$ERRS"
[ -n "$BT" ] && git worktree remove --force "$BT" 2>/dev/null
V=ok; [ -n "$BAD" ] && V="BAD:$BAD"
echo "MPVIEW SUMMARY $FPS_LINE | $PIX_LINE | $MPS_LINE | script errors: $ERRS | VERDICT $V"
[ -z "$BAD" ]
