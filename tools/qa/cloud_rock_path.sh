#!/usr/bin/env bash
# Lane rock-path, cloud only (breaks copies of the tree). In this order, each result printed as it comes:
#   PARSE CHECK of every script changed since BASE (stops on an error); TESTS (names, comma separated), four at a time;
#   RED PROOFS: each repair put back to the old rule in its own copy (tools/qa/rock_red.py): the named test must fail
#   on a check of its own with no script error; ECON=1: hands-off economy, 4 seeds, 3 years, this tree twice and BASE.
# Judge by "ROCK GATE OK|BAD". Needs --fetch-depth 0 --artifacts "*_out/*.log".
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only"; exit 1; }
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=${BASE:-de30a0bfc}
OUT=$PWD/rock_out
ERR='SCRIPT ERROR|Parse Error|Error calling method'
mkdir -p "$OUT"
bash tools/qa/cloud_left_parse.sh "$BASE" || { echo "ROCK GATE BAD parse"; exit 1; }
bad=0
slot() { while [ "$(jobs -rp | wc -l)" -ge 4 ]; do wait -n; done; }
tests() {   # tree log test-file
	XDG_DATA_HOME="/tmp/home_$2" COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$3 capped "$OUT/$2.log" 900 "$G" --headless --path "$1" -s tests/run_tests.gd
}
one() {
	local f=$OUT/t_$1.log ok=BAD t0=$SECONDS
	tests . "t_$1" "$1"
	grep -aqE "[1-9][0-9]* passed, 0 failed" "$f" && ! grep -aqE "$ERR" "$f" && ok=OK
	echo "TEST $ok $1: $(grep -aE '[0-9]+ passed' "$f" | tail -1) errors=$(grep -aEc "$ERR" "$f") $((SECONDS - t0)) s"
	grep -aE "^FAIL|$ERR|^  \[|^ROCKPATH" "$f" | cut -c1-330 | head -30
}
for t in ${TESTS//,/ }; do slot; one "$t" & done
wait
for t in ${TESTS//,/ }; do
	grep -aqE "[1-9][0-9]* passed, 0 failed" "$OUT/t_$t.log" && ! grep -aqE "$ERR" "$OUT/t_$t.log" || { bad=1; echo "NOT GREEN $t"; }
done
echo "TESTS GATE $([ $bad = 0 ] && echo OK || echo BAD)"
red() {   # name test
	local d=/tmp/red_$1 f=$OUT/red_$1.log e says=GREEN
	mkdir -p "$d"
	tar --exclude=./.git --exclude=./rock_out --exclude='./*.zip' --exclude='./Godot_v*' -cf - . | tar -xf - -C "$d"
	if ! python3 tools/qa/rock_red.py "$d" "$1"; then echo "PROOF BAD $1 (nothing changed)"; return; fi
	tests "$d" "red_$1" test_rock_path
	e=$(grep -aEc "$ERR" "$f")
	grep -aqE "^FAIL [a-z0-9_.]*:$2( |\$)" "$f" && [ "$e" = 0 ] && says=RED
	echo "PROOF $says $1 -> $2 errors=$e: $(grep -aE "^  \[" "$f" | grep -am1 -F ":$2]" | sed -E 's/^ *\[[^]]*\] *//' | cut -c1-200)"
	echo "      all red: $(grep -aoE "^FAIL [a-z0-9_.]*:[a-z0-9_]*" "$f" | sed 's/.*://' | tr '\n' ' ')"
	[ $says = RED ] && : > "$OUT/red_$1.ok"
	rm -rf "$d"
}
if [ "${REDS:-1}" = 1 ]; then
	n=0
	while read -r name t; do n=$((n + 1)); slot; red "$name" "$t" & done < <(python3 tools/qa/rock_red.py list | tr -d '\r' | grep -E "^(${ONLY:-.*}) ")
	wait
	r=$(find "$OUT" -name 'red_*.ok' | wc -l)
	echo "RED PROOFS red=$r of $n"
	[ "$n" -gt 0 ] && [ "$r" = "$n" ] || bad=1
fi
if [ "${ECON:-0}" = 1 ]; then
	git worktree add -q /tmp/base "$BASE" && bash tools/godot_import.sh "$G" /tmp/base || bad=1
	for run in head head2 base; do
		D=.; [ $run = base ] && D=/tmp/base
		XDG_DATA_HOME="/tmp/home_e$run" capped "$OUT/econ_$run.log" 2400 "$G" --headless --path $D -s tools/econ_sim.gd -- --seeds=1..4 --years=3 --cit --policy=hands_off --quiet &
	done
	wait
	for run in head head2 base; do
		echo "== econ $run"; grep -aE "^seed=[0-9]+ years|^OK|^FAIL|$ERR" "$OUT/econ_$run.log" | cut -c1-260
	done
	a=$(grep -aE "^seed=[0-9]+ years|^OK|^FAIL" "$OUT/econ_head.log"); b=$(grep -aE "^seed=[0-9]+ years|^OK|^FAIL" "$OUT/econ_head2.log")
	if [ -n "$a" ] && [ "$a" = "$b" ] && grep -aq "^OK" "$OUT/econ_head.log" && ! grep -aqE "^FAIL|$ERR" "$OUT/econ_head.log"; then echo "ECON OK, repeats itself"; else echo "ECON BAD"; bad=1; fi
fi
echo "ROCK GATE $([ $bad = 0 ] && echo OK || echo BAD)"
