#!/usr/bin/env bash
# Lane look-lk8: the look-pass shot set, base vs lane, on ONE runner (Linux, software GL under xvfb). Builds
# <base-ref> and <lane-ref> as two side worktrees (both get THIS checkout's tools/look_shots.gd), shoots every view at
# every size on each side (fresh user data dir per process, --fixed-fps 30), then diffs them pixel by pixel.
#   bash tools/cloud_look_shots.sh <base-ref> <lane-ref>      ("." = this checkout's HEAD)
# env: LS_VIEWS ("town_noon town_night industry map title")  LS_SIZES ("1280x720,1920x1080,393x852,320x568")
#      LOOK_LANE_PATCH_B64: a base64 `git diff` applied on top of the lane tree only (never-pushed smoke changes)
# Out: artifacts/look_shots/base/<view>_<WxH>.png, .../lane/..., .../diff/... (lane greyed, changed pixels magenta)
# Lines: LOOKSHOT <view> <WxH> changed=<pct>% px=<n>   then LOOKSHOT DIFF END shots=<n> changed_shots=<n> missing=<n>
# cloudtest --committed --display --fetch-depth 0 --timeout 40 --artifacts "artifacts/look_shots/**" --setup "<SGL>" -- "bash tools/cloud_look_shots.sh <base> ."
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
BASE_REF=${1:?usage: cloud_look_shots.sh <base-ref> <lane-ref>}
LANE_REF=${2:?usage: cloud_look_shots.sh <base-ref> <lane-ref>}
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
HERE=$PWD
VIEWS=${LS_VIEWS:-town_noon town_night industry map title}
SIZES=${LS_SIZES:-1280x720,1920x1080,393x852,320x568}
A=$HERE/artifacts/look_shots
rm -rf "$A"
mkdir -p "$A/base" "$A/lane" "$A/diff" "$A/logs"
side_tree() {
	local d=$HERE/../ls_$1 ref=$2
	[ "$ref" = "." ] && ref=HEAD
	rm -rf "$d"
	git worktree add -q --detach "$d" "$ref" >"$A/logs/wt_$1.err" 2>&1 || { echo "LOOKSHOT no tree for $1 ($ref): $(head -2 "$A/logs/wt_$1.err")" >&2; return 1; }
	mkdir -p "$d/tools"
	cp "$HERE/tools/look_shots.gd" "$d/tools/look_shots.gd"
	echo "$d"
}
B=$(side_tree base "$BASE_REF") || exit 1
L=$(side_tree lane "$LANE_REF") || exit 1
if [ -n "${LOOK_LANE_PATCH_B64:-}" ]; then
	echo "$LOOK_LANE_PATCH_B64" | base64 -d >"$A/logs/lane.patch"
	git -C "$L" apply "$A/logs/lane.patch" || { echo "LOOKSHOT lane patch did not apply"; exit 1; }
	echo "LOOKSHOT lane patch: $(git -C "$L" diff --stat | tail -1)"
fi
echo "LOOKSHOT base $(git -C "$B" log --oneline -1 | cut -c1-80)"
echo "LOOKSHOT lane $(git -C "$L" log --oneline -1 | cut -c1-80)$([ -n "${LOOK_LANE_PATCH_B64:-}" ] && echo ' + patch')"
for D in "$B" "$L"; do bash "$HERE/tools/godot_import.sh" "$G" "$D" "$A/logs/import_$(basename "$D").log" || exit 1; done
for side in base lane; do
	D=$B; [ "$side" = lane ] && D=$L
	for V in $VIEWS; do
		extra="--no-title --seed=77"; [ "$V" = title ] && extra="--seed=77"
		U=$(mktemp -d)
		(cd "$D" && XDG_DATA_HOME=$U timeout 400 $G --path . --rendering-driver opengl3 --resolution 1280x720 --fixed-fps 30 \
			-s tools/look_shots.gd -- --view="$V" --out="$A/$side" --sizes="$SIZES" $extra >"$A/logs/${side}_$V.log" 2>&1)
		rm -rf "$U"
		grep -E "^LOOKSHOT (setup|END)" "$A/logs/${side}_$V.log" | sed "s/^/[$side] /"
		grep -q "^LOOKSHOT END" "$A/logs/${side}_$V.log" || echo "[$side] LOOKSHOT $V no END line: $(grep -m1 -E 'SCRIPT ERROR|ERROR' "$A/logs/${side}_$V.log")"
	done
done
echo "SCRIPT ERROR lines: base $(cat "$A"/logs/base_*.log | grep -c 'SCRIPT ERROR') lane $(cat "$A"/logs/lane_*.log | grep -c 'SCRIPT ERROR')"
(cd "$B" && timeout 600 $G --headless --path . -s tools/look_shots.gd -- --diff="$A/base,$A/lane,$A/diff" 2>&1) | grep -E "^LOOKSHOT|SCRIPT ERROR"
