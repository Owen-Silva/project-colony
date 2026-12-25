#!/usr/bin/env bash
# Lane space-open, item 6: tools/qa/space_chain.gd on cloud, one whole played game from a new world to a town on
# another planet. Judge by "CHAIN GATE OK|BAD"; above it stand every run's milestones (MS), every place it got stuck
# (STUCK, with why) and its one judged CHAIN line. Whole logs in the artifacts. The first argument is the mode:
#   charter   first and cheap: seeds 1 and 2, only to the town charter. Does the played game work at all?
#   full      seeds 1 and 2 and a seed with a lava or barren planet near home, to a town alive there, normal costs
#   seeds     seeds 5 and 7 to the first launch (a change of the town's economy). WITHOUT=<commit> plays it with
#             sim/citizens/host_colony.gd as it was in that commit, to compare (needs --fetch-depth 0).
#             SEEDS="1 2 3" plays those; UNTIL, STUCK and GIVE_UP go to the player (minutes)
#   cost      seeds 1 and 2 with the three space techs at 60 and at 40 percent (only in this tool, never in the game)
# Every run ends by itself: game days (DAYS), real seconds (WALL), 200 stuck minutes, 2 MB of its own lines, 20 MB of log.
# cloudtest --committed --timeout 170 --artifacts "chain_out/*.log" --setup "$SH" -- "bash tools/qa/cloud_space_chain.sh charter"
set -u
MODE=${1:-charter}
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OUT=$PWD/chain_out
mkdir -p "$OUT"
if [ -n "${WITHOUT:-}" ]; then
	git show "$WITHOUT:sim/citizens/host_colony.gd" > sim/citizens/host_colony.gd || { echo "CHAIN GATE BAD no commit $WITHOUT"; exit 1; }
	echo "WITHOUT: host_colony.gd of $WITHOUT"
fi
case "$MODE" in
	charter) DAYS=${DAYS:-20}; WALL=${WALL:-3000} ;;
	full | cost | seeds) DAYS=${DAYS:-60}; WALL=${WALL:-8400} ;;
	*) echo "CHAIN GATE BAD unknown mode $MODE"; exit 1 ;;
esac
bash tools/godot_import.sh "$G" . "$OUT/import.log" || { echo "CHAIN GATE BAD import"; exit 1; }
timeout 900 "$G" --headless --path . -s tools/qa/space_parse.gd -- --all > "$OUT/parse.log" 2>&1
if ! grep -aq "^PARSE GATE OK" "$OUT/parse.log" || grep -aqE "SCRIPT ERROR|Parse Error" "$OUT/parse.log"; then
	grep -aE "PARSE|SCRIPT ERROR|Parse Error|  at:" "$OUT/parse.log" | head -40
	echo "CHAIN GATE BAD parse"
	exit 1
fi
grep -a "^PARSE GATE" "$OUT/parse.log"
. tools/qa/cloud_capped.sh
one() { # <name> <args of space_chain.gd...>
	local name=$1
	shift
	capped "$OUT/$name.log" $((WALL + 300)) "$G" --headless --path . -s tools/qa/space_chain.gd -- "$@" --days="$DAYS" --wall="$WALL"
}
export -f one capped
export G OUT DAYS WALL
rows=""
add() { rows+="$*"$'\n'; }
case "$MODE" in
	charter)
		for s in 1 2; do add "charter_$s --seed=$s --until=charter"; done ;;
	full)
		for s in 1 2; do add "full_$s --seed=$s"; done
		capped "$OUT/list.log" 300 "$G" --headless --path . -s tools/qa/space_chain.gd -- --list=20
		pick=$(grep -aE "^LIST seed=[0-9]+ (.* )?(LAVA|BARREN)( |$)" "$OUT/list.log" | head -1)
		if [ -n "$pick" ]; then
			s=$(sed -E 's/^LIST seed=([0-9]+).*/\1/' <<<"$pick")
			kind=$(tr ' ' '\n' <<<"$pick" | grep -xE "LAVA|BARREN" | head -1 | tr 'A-Z' 'a-z')
			echo "the $kind planet: seed $s"
			add "full_${kind}_$s --seed=$s --planet=$kind"
		else
			echo "NOTE no seed from 1 to 20 has a lava or barren planet to land on near home: that run is left out"
		fi ;;
	seeds)
		for s in ${SEEDS:-5 7}; do add "seed_$s --seed=$s --until=${UNTIL:-launch} --stuck=${STUCK:-40} --give_up=${GIVE_UP:-200}"; done ;;
	cost)
		for s in 1 2; do for c in 60 40; do add "cost${c}_$s --seed=$s --cost=$c"; done; done ;;
esac
printf '%s' "$rows" | xargs -P "$(nproc)" -L 1 bash -c 'one "$@"' _
bad=0
while read -r name _; do
	[ -n "$name" ] || continue
	log=$OUT/$name.log
	echo "== $name"
	grep -am 5 -E "SCRIPT ERROR|Parse Error|Error calling method" "$log" && bad=1
	grep -aE "^(MS|STUCK|NOTE|END|LACK|ADV|ADVEND) " "$log" | cut -c1-400 | head -260
	grep -aE "^(ZERO|OP) " "$log" | tail -3 | cut -c1-600
	last=$(grep -aE "^CHAIN " "$log" | tail -1)
	echo "${last:-CHAIN MISSING $name BAD}" | cut -c1-1500
	[[ $last == *" OK" ]] || bad=1
done <<<"$rows"
echo "CHAIN GATE $([ $bad = 0 ] && echo OK || echo BAD)"
[ $bad = 0 ]
