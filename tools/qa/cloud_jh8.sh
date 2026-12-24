#!/usr/bin/env bash
# lane join-hitch, cloud only: the last tests of the lane (paced host, the save's own copy, a writer that breaks off),
# then each of them with its repair taken out again (must be red). Needs the whole history (cloudtest --fetch-depth 0).
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q -o g.zip
TIP=$(git rev-parse HEAD)
echo "##### PROBE: what a thread gives back whose function a script error ended (one script error is meant)"
cat > probe.gd <<'GD'
extends SceneTree
static func _bad() -> String:
	var d = {}
	return d.nothing.more
func _init() -> void:
	var th := Thread.new()
	th.start(_bad)
	print("PROBE gives ", var_to_str(th.wait_to_finish()))
	quit()
GD
timeout 60 $G --headless -s probe.gd 2>&1 | grep -aE "PROBE|SCRIPT ERROR"
rm -f probe.gd
echo "##### NEW tests"
TESTS="save_thread join_load join_spread bio_flash world_backups server_ savefix two_worlds" bash tools/qa/cloud_jh_tests.sh
old() {   # old <what> <tests>: red is wanted; then the tip's files again
	git diff --stat HEAD | tail -1
	echo "##### OLD tests: $1"
	TESTS=$2 bash tools/qa/cloud_jh_tests.sh
	git checkout -q "$TIP" -- game net sim
}
git checkout -q 14e3006f2 -- game/world_store.gd || exit 1
old "a broken off save is not noticed" save_thread
sed -i 's/to_save(sim, settings_version, true).duplicate(true)/to_save(sim, settings_version, true)/' sim/save_system.gd
old "the save's copy is the live world" save_thread
sed -i 's/^\tls.spread = true$/\tls.spread = false/' net/session.gd
old "the host loads in one frame" join_load
git status --short | head -5
echo "##### jh8 DONE"
