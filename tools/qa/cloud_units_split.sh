#!/usr/bin/env bash
# As cloud_units.sh, but the files are shared out over the cores, each core in its own copy of the tree.
#   bash tools/qa/cloud_units_split.sh test_a test_b ...     Judge by "UNITS SPLIT files=N ok=N bad=0".
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only"; exit 1; }
n=$(nproc)
for i in $(seq "$n"); do
	mkdir -p "/tmp/u$i"; tar cf - --exclude=./.git . | tar xf - -C "/tmp/u$i"
done
for f in "$@"; do echo "$f"; done >/tmp/files.txt
one() {
	cd "/tmp/u$1" || exit 1
	export HOME="/tmp/h$1" COLONY_TEST_LOCK=0; mkdir -p "$HOME"
	while :; do
		f=$(flock /tmp/files.lock bash -c 'head -1 /tmp/files.txt; sed -i 1d /tmp/files.txt')
		[ -n "$f" ] || break
		bash tools/qa/cloud_units.sh "$f" >"/tmp/$f.said" 2>&1
		flock /tmp/said.lock grep -v "^UNITS SUMMARY" "/tmp/$f.said"
	done
}
for i in $(seq "$n"); do one "$i" & done
wait
ok=$(cat /tmp/*.said | grep -c "^UNITS ok"); bad=$(cat /tmp/*.said | grep -c "^UNITS BAD")
echo "UNITS SPLIT files=$# ok=$ok bad=$bad"
[ "$ok" = "$#" ]
