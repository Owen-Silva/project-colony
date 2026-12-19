#!/usr/bin/env bash
# Lane bio-flash: the first frames of a gen 2 landing, base vs lane on ONE runner (Linux, xvfb, llvmpipe), plus the
# landing timings (landing_wait_ms / landing_swap_ms / landing_bake_ms) of both. Builds <base-ref> as a side
# worktree and gives it THIS checkout's tools/bio_flash_shots.gd, so the shot tool never differs.
#   bash tools/cloud_bio_flash.sh <base-ref>
# env: BF_SEEDS (77,424242)  BF_RES (1280x720)  BF_REPS (1: landings per side, ABBA order when 2+)
# Shots: shots/<side>/<side>_s<seed>_<f01|f10|f30|f60|swap|swap_p05>.png
# Judge: "BIOFLASH DONE lane ... bare_pending_frames 0" (no frame drawn bare while the bake was pending) and the
# base line's bare_pending_frames > 0 (the flash this lane removes); BIOFLASH LANDING lines carry the timings.
# cloudtest --committed --display --fetch-depth 0 --timeout 40 --artifacts "shots/**" --setup "<SGL>" -- "bash tools/cloud_bio_flash.sh 76ec2fa2"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
BASE_REF=${1:?usage: cloud_bio_flash.sh <base-ref>}
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
HERE=$PWD
SEEDS=${BF_SEEDS:-77,424242}
RES=${BF_RES:-1280x720}
REPS=${BF_REPS:-1}
lscpu | grep -E "Model name|^CPU\(s\)" || true
git log --oneline -1
B=$HERE/../bf_base
rm -rf "$B"
git worktree add -q --detach "$B" "$BASE_REF" || { echo "BIOFLASH no base tree"; exit 1; }
cp tools/bio_flash_shots.gd "$B/tools/"
"$G" --headless --path . --import >/dev/null 2>&1
"$G" --headless --path "$B" --import >/dev/null 2>&1
run() {   # side tree
	mkdir -p "$HERE/shots/$1"
	timeout 900 "$G" --path "$2" --resolution "$RES" --rendering-driver opengl3 -s tools/bio_flash_shots.gd -- \
		--no-title --out="$HERE/shots/$1" --tag="$1" --seeds="$SEEDS" 2>&1 | grep -E "BIOFLASH|SCRIPT ERROR|Parse Error" | head -80
}
for i in $(seq 1 "$REPS"); do
	if [ $((i % 2)) -eq 1 ]; then run base "$B"; run lane "$HERE"; else run lane "$HERE"; run base "$B"; fi
done
