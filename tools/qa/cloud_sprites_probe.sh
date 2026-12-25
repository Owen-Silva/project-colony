#!/usr/bin/env bash
# Lane sprite-spikes: which piece of the "sprites" part of a frame jumps (game/sprite_probe.gd, --bench-sprites), in the
# scenes of the laptop speed kit. Each scene runs with software GL and with no screen at all (many more frames).
# Scene town-both = the kit's sun and weather switches on. Scene town-load = town while SP_LOAD busy loops per core fight for
# the machine: the control. Jumps there with a flat ALLCPU show what a frame looks like that only waited for a core.
#   SP_SCEN ("town town500 day")  SP_REPS (2)  SP_SECS (32)  SP_MODES ("gl none")  SP_BASE (parse check against this commit)
# cloudtest --committed --display --fetch-depth 0 --setup "<SGL>" -- "bash tools/qa/cloud_sprites_probe.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/qa/cloud_left_parse.sh "${SP_BASE:-0dec39e54ca84ebb39d6d84bac9114a1aed03ace}" || { echo "SPRITES GATE BAD parse"; exit 1; }
lscpu | grep -E "Model name|^CPU\(s\)"
O=shots/sprites; mkdir -p $O
args_of() {
	case $1 in
		town) echo "--bench-downtown=60 --bench-local=day --bench-sky=clear" ;;
		town-load) echo "--bench-downtown=60 --bench-local=day --bench-sky=clear" ;;
		town-both) echo "--bench-downtown=60 --bench-local=day --bench-sky=clear --bench-sun --bench-wx" ;;
		town500) echo "--bench-downtown=60 --bench-local=day --bench-sky=clear --bench-crowd=500" ;;
		day) echo "--bench-local=day --bench-sky=clear --bench-stay" ;;
	esac
}
bad=0
for r in $(seq 1 "${SP_REPS:-2}"); do
	for S in ${SP_SCEN:-town town500 day}; do
		for M in ${SP_MODES:-gl none}; do
			D="--rendering-driver opengl3"; [ $M = none ] && D="--headless"
			L=$O/$S-$M-$r.log
			U=$(mktemp -d)
			LOADS=()
			if [ $S = town-load ]; then
				for i in $(seq 1 $(( $(nproc) * ${SP_LOAD:-2} ))); do ( while :; do :; done ) & LOADS+=($!); done
			fi
			XDG_DATA_HOME=$U capped $L 400 "$G" --path . $D --resolution 1280x720 -- --bench="${SP_SECS:-32}" --seed=77 --worldgen=2 \
				--update-url=http://127.0.0.1:9/none $(args_of $S) --bench-sprites
			[ ${#LOADS[@]} -gt 0 ] && { kill "${LOADS[@]}"; wait "${LOADS[@]}" 2>/dev/null; }
			rm -rf "$U"
			echo "== $S $M run $r"
			grep -aE "^SPRITES|^BENCH (dist|downtown setup|downtown end|crowd|result|colony|prof)|SCRIPT ERROR|Parse Error|Error calling" $L | cut -c1-420
			grep -aqE "SCRIPT ERROR|Parse Error|Error calling method" $L && bad=1
			grep -aqE "^SPRITES frames=[1-9]" $L || { echo "no SPRITES lines"; tail -5 $L; bad=1; }
		done
	done
done
echo "SPRITES GATE $([ $bad = 0 ] && echo OK || echo BAD)"
