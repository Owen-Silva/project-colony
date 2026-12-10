#!/usr/bin/env bash
# Lane prewarm3: same-runner A/B of game/prewarm.gd on llvmpipe (cloudtest gl job; the setup of tools/qa/cloud_soak.sh).
# Each run is tools/perf/cloud_spike.sh for ONE world, with every shader disk cache wiped first so each process starts
# cold (a second Godot process in a job is otherwise warm). Configs (env for game/prewarm.gd):
#   on    = shipped (no env)            off   = COLONY_PREWARM=0
#   nosw  = the prewarm without its draw-state swatch (COLONY_PREWARM_SWATCH=0; lane prewarm7)
# (round 3 also had "press" = a COLONY_PREWARM_PRESS=1 menu-bar probe: no gain, removed.)
# ORDER (default "on off off on") runs per world in that order, worlds interleaved, to cancel runner drift.
#   cloudtest --committed ... -- "WORLDS='s7 sb7' GDAYS=4 bash tools/perf/prewarm_ab.sh"
# Judge by the "AB <cfg> <world>" header + its LOAD / PREWARM / STEADY / TOUR day=1 step=1,5 lines.
set -u
ORDER=${ORDER:-on off off on}
WORLDS=${WORLDS:-s7 sb7}
GDAYS=${GDAYS:-4}
wipe() {
	for d in "$HOME/.cache" "$HOME/.local/share/godot" ./.godot; do
		[ -d "$d" ] || continue
		find "$d" -maxdepth 6 -type d -iname '*shader*cache*' -prune -print 2>/dev/null | while read -r x; do
			echo "  wipe $x ($(du -sk "$x" 2>/dev/null | cut -f1) KB)"
			rm -rf "$x"
		done
	done
}
mkdir -p qa_out
i=0
for cfg in $ORDER; do
	for w in $WORLDS; do
		i=$((i + 1))
		echo "== AB run $i: $cfg $w"
		wipe
		case "$w" in
			s7) WS="SEEDS=7 SANDBOX=0" ;;
			sb7) WS="SEEDS= SANDBOX=1" ;;
			*) echo "unknown world $w"; continue ;;
		esac
		case "$cfg" in
			on) EV="" ;;
			off) EV="COLONY_PREWARM=0" ;;
			nosw) EV="COLONY_PREWARM_SWATCH=0" ;;
			*) echo "unknown cfg $cfg"; continue ;;
		esac
		rm -rf qa_out/soak                        # cloud_spike.sh greps every *_game.log: only this run's
		env $WS $EV GDAYS="$GDAYS" PROF=1 bash tools/perf/cloud_spike.sh >qa_out/ab_run.txt 2>&1
		grep -E "^SOAK RESULT" qa_out/ab_run.txt | sed "s/^/AB $cfg $w | /"
		grep -E "^(LOAD|PREWARM|STEADY|SCRIPT ERROR|Parse Error)|^TOUR [a-z0-9]+ day=1 step=(1|5) " qa_out/ab_run.txt |
			cut -c1-400 | sed "s/^/AB $cfg $w | /"
	done
done
echo "== AB done ($i runs)"
