#!/usr/bin/env bash
# lane join-hitch, cloud only: make worlds (MAKE=1, tools/qa/late_prof.gd) or unpack the kept ones, then time a join and
# a save on each (tools/qa/join_hitch.gd). Worlds are synthetic (SEED in late_prof.gd), never a player's.
# Env: MAKE=1 DAYS WALL SAMPLES (make), WORLDS="new d5 last", PROBE=1, VIEW=1, KILL=<rounds>. Artifacts: jh_out/*.zst jh_out/log*.
set -u
G=${G:-$(ls ./Godot_v4.7.2-stable_linux.x86_64 2>/dev/null)}
O=jh_out
mkdir -p $O
lscpu | grep -E "Model name|^CPU\(s\)"; free -m | sed -n 2p
bash tools/godot_import.sh "$G" . $O/import.log || exit 1
KEEP='^LP |^JH |SCRIPT ERROR|Parse Error|^ERROR|^   at:'
if [ "${MAKE:-0}" = 1 ]; then
	$G --headless --path . --script res://tools/qa/late_prof.gd -- mode=long out=$O fam=40,35,30,25,20,15 days=1 wall=0.05 samples=99 2>&1 | grep -aE "$KEEP" | tail -20
	mv $O/save_last.json $O/save_new.json
	$G --headless --path . --script res://tools/qa/late_prof.gd -- mode=long out=$O fam=40,35,30,25,20,15 days=${DAYS:-6} wall=${WALL:-60} samples=${SAMPLES:-5} 2>&1 | grep -aE "$KEEP" | grep -avE "^LP (part|worst|slow)" | tail -60
	for f in $O/save_*.json; do zstd -q -19 -k -f "$f" -o "$f.zst"; done
else
	for f in tools/qa/join_worlds/*.zst; do zstd -q -d -f "$f" -o "$O/$(basename "${f%.zst}")"; done
fi
ls -l $O | awk '{print $5, $9}'
WORLDS=${WORLDS:-$(cd $O && ls save_*.json | sed -E 's/save_(.*)\.json/\1/' | tr '\n' ' ')}
for w in $WORLDS; do
	$G --headless --path . -s res://tools/qa/join_hitch.gd -- mode=bench save=$O/save_$w.json label=$w 2>&1 | grep -aE "$KEEP"
	$G --headless --path . -s res://tools/qa/join_hitch.gd -- mode=receive save=$O/save_$w.json label=$w 2>&1 | grep -aE "$KEEP"
done
if [ "${KILL:-0}" -gt 0 ]; then
	bash tools/qa/kill_save.sh "$G" $O/save_${WORLDS##* }.json $KILL
fi
if [ "${VIEW:-0}" = 1 ]; then
	for w in $WORLDS; do
		timeout 900 xvfb-run -a -s "-screen 0 1280x720x24" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s res://tools/qa/join_hitch.gd -- --no-title mode=view save=$O/save_$w.json label=$w 2>&1 | grep -aE "$KEEP" | head -60
	done
fi
if [ "${PROBE:-0}" = 1 ]; then
	python3 tools/qa/late_prof_patch.py . || exit 1
	for w in $WORLDS; do
		$G --headless --path . -s res://tools/qa/join_hitch.gd -- mode=probe save=$O/save_$w.json label=$w 2>&1 | grep -aE "$KEEP"
	done
	git checkout -q -- sim
fi
echo "join_hitch DONE"
