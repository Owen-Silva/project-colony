#!/usr/bin/env bash
# The scripted town (tools/qa/bricks_town.gd) in BASE and in this tree, HASH line for HASH line. A town that differs is
# run again in BASE plus the sim/ part of ONE commit at a time, so each change has a name.
#   BASE=<sha> SEEDS="1 2 3" ARGS="--days=10" bash tools/qa/cloud_town_items.sh
# Judge by the "TOWN SAME|MOVED" lines and "TOWN ITEMS towns=N moved=M errors=0".
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only"; exit 1; }
export G=$PWD/Godot_v4.7.2-stable_linux.x86_64 OUT=$PWD/town_out ARGS=${ARGS:---days=10}
SEEDS=${SEEDS:-1 2 3}
mkdir -p "$OUT"
bash tools/godot_import.sh "$G" . "$OUT/import_tip.log" || { echo "TOWN ITEMS BAD import"; exit 1; }
git worktree add -q /tmp/t_base "$BASE" || exit 1
cp -r .godot /tmp/t_base/; bash tools/godot_import.sh "$G" /tmp/t_base "$OUT/import_base.log" || { echo "TOWN ITEMS BAD import"; exit 1; }
ln -sfn "$PWD" /tmp/t_tip
town() {      # side seed
	timeout 2400 "$G" --headless --path "/tmp/t_$1" -s tools/qa/bricks_town.gd -- --seed="$2" --wall=2300 $ARGS 2>&1 | head -c 20000000 >"$OUT/$1_$2.log"
	grep -aE "^HASH " "$OUT/$1_$2.log" | tr -d '\r' >"$OUT/$1_$2.hash"
	echo "$1 seed $2: $(wc -l <"$OUT/$1_$2.hash") hash lines, last: $(tail -1 "$OUT/$1_$2.hash" | cut -c1-160) errors $(grep -acE 'SCRIPT ERROR|Parse Error|Error calling' "$OUT/$1_$2.log")"
}
export -f town
for s in $SEEDS; do echo "base $s"; echo "tip $s"; done | xargs -P "$(nproc)" -L 1 bash -c 'town $0 $1'
moved=""
for s in $SEEDS; do
	if [ -s "$OUT/base_$s.hash" ] && cmp -s "$OUT/base_$s.hash" "$OUT/tip_$s.hash"; then echo "TOWN SAME $s"; else
		echo "TOWN MOVED $s, first difference: $(diff "$OUT/base_$s.hash" "$OUT/tip_$s.hash" | sed -n 2p | cut -c1-160)"; moved="$moved $s"; fi
done
jobs=/tmp/jobs.txt; : >$jobs
if [ -n "$moved" ]; then
	for c in $(git log --reverse --format=%h "$BASE..HEAD" -- sim); do
		cp -r /tmp/t_base "/tmp/t_$c"
		git show "$c" -- sim | (cd "/tmp/t_$c" && patch -p1 -s) || echo "PATCH BAD $c"
		for s in $moved; do echo "$c $s" >>$jobs; done
	done
	xargs -P "$(nproc)" -L 1 bash -c 'town $0 $1' <$jobs
	while read -r c s; do
		cmp -s "$OUT/base_$s.hash" "$OUT/${c}_$s.hash" && w=same || w=MOVES
		echo "ITEM $w seed $s: $(git log -1 --format='%h %s' "$c" | cut -c1-110)"
	done <$jobs
fi
echo "TOWN ITEMS towns=$(echo $SEEDS | wc -w) moved=$(echo $moved | wc -w) errors=$(cat "$OUT"/*.log | grep -acE 'SCRIPT ERROR|Parse Error|Error calling')"
