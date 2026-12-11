#!/usr/bin/env bash
# Lane perf-city (cloud, Linux + xvfb + llvmpipe): tools/perf_city_probe.gd on this tree, then (PCP_OTHER set, e.g.
# lane/cit-idle) on that branch's tip with this tree's probe copied in. Headless per-system tick cost + hash, then
# windowed frames at 1x/3x x zoom 0.5/1 and the layer ablation.
# cloudtest --committed --display --timeout 40 --artifacts "suite_out/**" --setup "<SGL>" -- "bash tools/cloud_perf_city.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p suite_out
run_tree() {   # $1 = tree dir, $2 = tag
	local D=$1 T=$2 L=$PWD/suite_out/pcp_$2.log
	: >"$L"
	(cd "$D" && $G --headless --path . --import >/dev/null 2>&1)
	echo "== $T headless" | tee -a "$L"
	(cd "$D" && timeout 900 $G --headless --path . -s tools/perf_city_probe.gd -- ${PCP_ARGS:-} >>"$L" 2>&1)
	echo "== $T windowed" | tee -a "$L"
	(cd "$D" && timeout 900 $G --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/perf_city_probe.gd -- --fps >>"$L" 2>&1)
	grep -E "^PCP " "$L" | sed "s/^/[$T] /"
	echo "[$T] script errors: $(grep -c 'SCRIPT ERROR' "$L")"
	grep -m 6 -A3 "SCRIPT ERROR" "$L" || true
}
run_tree "$PWD" "${PCP_TAG:-head}"
if [ -n "${PCP_OTHER:-}" ]; then
	git fetch -q --depth 1 origin "$PCP_OTHER" && git worktree add -q ../other FETCH_HEAD && cp tools/perf_city_probe.gd ../other/tools/ \
		&& echo "other tip: $(git -C ../other log --oneline -1)" && run_tree "$PWD/../other" "other"
fi
