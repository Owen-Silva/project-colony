#!/usr/bin/env bash
# Tower district: saves made by v0.2.10 and by the tree before the branch (BASE) are loaded, saved and played on by
# BASE and by this tree; the written worlds must be the same bytes. Then two clients paint in the same order.
# Needs full history (cloudtest --fetch-depth 0) and Godot in the checkout. Last line: DISTRICT CARRY ok | FAIL.
#   BASE=<sha> bash tools/cloud_district_carry.sh
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
HEAD=$PWD
BAD=0
run() { # <tree> <name> <args...>
	local tree=$1 name=$2; shift 2
	timeout 1200 "$G" --headless --path "$tree" -s tools/district_carry.gd -- "$@" >"/tmp/$name.log" 2>&1
	echo "== $name"; grep -a "^CARRY" "/tmp/$name.log" || { BAD=1; echo "no result"; tail -5 "/tmp/$name.log"; }
	grep -aq "^CARRY.*FAIL" "/tmp/$name.log" && BAD=1
	local n; n=$(grep -c "SCRIPT ERROR" "/tmp/$name.log"); echo "script errors: $n"
	[ "$n" = 0 ] || { BAD=1; grep -a -m3 -A2 "SCRIPT ERROR" "/tmp/$name.log"; }
}
git worktree add -q /tmp/old v0.2.10 && git worktree add -q /tmp/base "$BASE" || { echo "DISTRICT CARRY FAIL no trees"; exit 1; }
for t in /tmp/old /tmp/base; do cp tools/district_carry.gd "$t/tools/"; done
for t in /tmp/old /tmp/base "$HEAD"; do timeout 400 "$G" --headless --path "$t" --import >/dev/null 2>&1; done
run /tmp/old make_old --mode=make --out=/tmp/old.json
run /tmp/base make_base --mode=make --out=/tmp/dev.json
run "$HEAD" make_head --mode=make --out=/tmp/head.json
for s in old dev; do
	run /tmp/base "${s}_base" --mode=carry --in=/tmp/$s.json --out=/tmp/${s}_base
	run "$HEAD" "${s}_head" --mode=carry --in=/tmp/$s.json --out=/tmp/${s}_head
	for k in 0 1; do
		if [ -s /tmp/${s}_base.$k ] && cmp /tmp/${s}_base.$k /tmp/${s}_head.$k; then
			echo "SAME $s.$k $(wc -c </tmp/${s}_head.$k) bytes $(sha256sum </tmp/${s}_head.$k | cut -c1-16)"
		else BAD=1; echo "DIFFERENT $s.$k"; fi
	done
done
run "$HEAD" duo --mode=duo --in=/tmp/dev.json
[ $BAD = 0 ] && echo "DISTRICT CARRY ok" || echo "DISTRICT CARRY FAIL"
