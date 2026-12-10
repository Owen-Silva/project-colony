#!/usr/bin/env bash
# Frame-spike soak on cloud (lane day2-hitch): tools/qa/cloud_soak.sh with tools/perf/spike_soak.gd in place of
# tools/qa/soak.gd (same env: SEEDS, SANDBOX, GDAYS, TPF, TOUR, PROF...; MODE is forced to game), then the tracer's
# SPIKE / TOUR / FRAMES lines from each game log. Extra tracer args: SPIKE_MS (default 250).
#   cloudtest --committed --timeout 60 --setup "<cloud_soak.sh's setup>" --artifacts "qa_out/**" -- \
#     "SEEDS=7 SANDBOX=1 GDAYS=4 bash tools/perf/cloud_spike.sh"
# Judge by the "SOAK RESULT" lines (unchanged) and the "SPIKE" lines.
set -u
SPIKE_MS=${SPIKE_MS:-250}
mkdir -p qa_out
sed -e 's#tools/qa/soak.gd#tools/perf/spike_soak.gd#g' \
	-e 's#--out="\$OUT" "\$@"#--out="$OUT" --spike='"$SPIKE_MS"' "$@"#g' tools/qa/cloud_soak.sh >qa_out/cloud_spike_run.sh
MODE=game bash qa_out/cloud_spike_run.sh
for L in qa_out/soak/*_game.log; do
	echo "== tracer: $L"
	grep -E "^(SPIKE|TOUR|FRAMES|LOAD|PREWARM|PROBE|STEADY|SCRIPT ERROR|Parse Error)" "$L" | cut -c1-900
done
