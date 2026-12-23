#!/usr/bin/env bash
# lane join-hitch, cloud only: every test of the lane, the new ones on the older files (must be red), then the pictures.
# The older pictures come first: the first game on a machine pays for its cold caches. The single player landings take
# turns (one to warm up, then older / new twice). Needs the whole history (cloudtest --fetch-depth 0). NOPICS=1: the tests
# only; NOTESTS=1: the pictures only.
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q -o g.zip
TIP=$(git rev-parse HEAD)
game() {   # game <commit>: that commit's game files
	git checkout -q "$1" -- game || exit 1
}
if [ -z "${NOTESTS:-}" ]; then
	echo "##### NEW tests"
	TESTS="mp_drop bio_flash reattach map biomes_view mp_view mp_quiet test_net_ server_mode join_spread mp_link mp_claim" bash tools/qa/cloud_jh_tests.sh
	for c in e9bbc70c2 a58f67dda; do
		game $c
		echo "##### OLD tests ($c game files)"
		TESTS=bio_flash bash tools/qa/cloud_jh_tests.sh
	done
	game "$TIP"
	git checkout -q dc4479a6a -- net/session.gd || exit 1
	echo "##### OLD tests (dc4479a6a session.gd)"
	TESTS=mp_drop bash tools/qa/cloud_jh_tests.sh
	git checkout -q "$TIP" -- net/session.gd || exit 1
fi
if [ -n "${NOPICS:-}" ]; then echo "##### jh7 DONE"; exit 0; fi
game e9bbc70c2
echo "##### WARM landings"
SOLO=only OUT=qa_out/warm bash tools/qa/cloud_mp_blink.sh
for n in 1 2; do
	game e9bbc70c2
	echo "##### OLD landings $n"
	SOLO=only OUT=qa_out/solo_old$n bash tools/qa/cloud_mp_blink.sh
	game "$TIP"
	echo "##### NEW landings $n"
	SOLO=only OUT=qa_out/solo_new$n bash tools/qa/cloud_mp_blink.sh
done
game e9bbc70c2
echo "##### OLD pictures"
OUT=qa_out/old bash tools/qa/cloud_mp_blink.sh
game "$TIP"
echo "##### NEW pictures"
OUT=qa_out/new bash tools/qa/cloud_mp_blink.sh
git status --short | head -5
echo "##### jh7 DONE"
