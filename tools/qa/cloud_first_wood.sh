#!/usr/bin/env bash
# Lane first-hour, cloud: tools/qa/first_wood_probe.gd before (a copy of this tree with the woodcutter reserve taken
# out of Citizens._grant) and after, 6 seeds x Easy / Normal / Hard, with a player who places a woodcutter at 60 s and
# one who never does. DAYS=20 for the long one: the woodcutter town signs its charter after
# day 10 (companies, so bankruptcies), the other never. Judge by "FIRST WOOD runs=72 of 72 script errors: 0".
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OUT=$PWD/wood_out
mkdir -p "$OUT"
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1
B=$(cd .. && pwd)/wood_base
rm -rf "$B"; mkdir "$B"
tar --exclude=./wood_out --exclude=./.git --exclude='./Godot_v*' --exclude=./g.zip -cf - . | tar -xf - -C "$B"
sed -i 's/return keep > 0 and int(pub/return false and int(pub/' "$B/sim/citizens/citizens.gd"
echo "before side differs by: $(diff sim/citizens/citizens.gd "$B/sim/citizens/citizens.gd" | grep -c '^>') line (want 1)"
[ "$(diff sim/citizens/citizens.gd "$B/sim/citizens/citizens.gd" | grep -c '^>')" = 1 ] || exit 1
jobs_list() {
	for place in 1 0; do for seed in ${SEEDS:-1 2 3 5 7 11}; do for diff in 0 1 2; do for side in base lane; do
		echo "$side $diff $place $seed"
	done; done; done; done
}
export G OUT B
one() {
	local d=$PWD
	[ "$1" = base ] && d=$B
	XDG_DATA_HOME="$OUT/home_$1_$2_$3_$4" timeout 3000 "$G" --headless --path "$d" -s tools/qa/first_wood_probe.gd -- \
		--side="$1" --diff="$2" --place="$3" --seed="$4" --days="${DAYS:-3}" --charter="$(( $3 * 10 ))" 2>&1 | head -c 2000000 >"$OUT/$1_$2_$3_$4.log"
}
export -f one
N=$(jobs_list | wc -l)
jobs_list | xargs -P "$(nproc)" -L 1 bash -c 'one "$@"' _
cat "$OUT"/*_*_*_*.log | grep -hE "^FIRSTWOOD side" | sort | tee "$OUT/rows.txt"
cat "$OUT"/*_*_*_*.log | grep -A3 -E "SCRIPT ERROR|Parse Error|Error calling" | head -20
echo "FIRST WOOD runs=$(cat "$OUT"/*_*_*_*.log | grep -cE '^FIRSTWOOD side') of $N script errors: $(cat "$OUT"/*_*_*_*.log | grep -cE 'SCRIPT ERROR|Parse Error|Error calling')"
